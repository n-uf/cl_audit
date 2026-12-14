cl_ui: the look of the cl_* apps (cl_audit, cl_quick): tokens, shapes, controls and settings parts, as SwiftUI and AppKit
views. One module, `cl_ui` (`Sources/`); `import cl_ui`. See README.md.

- Look only. It imports SwiftUI, AppKit and Foundation, nothing else: no cl_kit module, no app module. It names no app,
  never logs, and has no preferences (`UserDefaults`, `@AppStorage`), no files (`FileManager`), no processes
  (`Process`, `NSWorkspace`), no notifications (`NotificationCenter`) and no `#if` check flags. `scripts/modules.sh` lints
  this before every build (`ui_lint`); keep it passing, never weaken it.
- Domain-free: a piece that needs to know about accounts, profiles, levels or addresses takes a slot (a generic view) or a
  plain value (`LevelTone`, a stand-in view), and the app supplies the rest. What is built only from cl_ui's own tokens and
  shapes and names no domain belongs here, even if one app uses it today.
- macOS 13 APIs only (the apps' target), built `-application-extension` (`scripts/modules.sh`). Source only, built with
  `swiftc`; no SwiftPM, no Xcode project, no prebuilt binaries.
- No renames, no API redesigns and no behaviour changes in a move. Type names are not prefixed: the module name
  namespaces them. Test seams (a `static var`, a parameter marked "renders only") stay as they are; the apps' checks reach
  internals with `@testable import cl_ui` on a build with `-enable-testing`.
- `Sources/Faces.swift`, `Style.swift` and `SettingsParts.swift` and `Gallery/main.swift` came from cl_audit's
  `Modules/cl_ui/` byte for byte when this repository began; from then on cl_ui is the one place they change.
- Every change: the gallery is green (`scripts/gallery.sh`), the affected apps' touched render prefixes are unchanged (or the
  change is intended and listed in the PR), one CHANGELOG line, and a calver tag. Try a change in an app without a tag
  first: edit here, then in the app's worktree `CL_UI_LOCAL=<this worktree> ./build.sh --no-install` or its render
  prefixes; the app refuses to install or release while `CL_UI_LOCAL` is set.
- Changes are pull requests, each reviewed by someone (or some agent) other than its author; merge with `--rebase`. A release
  is a pull request that sets `VERSION` and adds a CHANGELOG entry (`## <VERSION>`); once merged, `scripts/release.sh`
  checks (the gallery green here and in CI on that commit, the entry there) and tags `v<VERSION>`. Tags are never moved or
  reused.
- Apps vendor a tag (`scripts/vendor.sh ui <tag>` in the app, which also records a content hash) and never edit their
  copy; every app build checks the copy against its tag (`scripts/vendor.sh --check`). Apps may sit on different tags for a
  while, since cl_ui is a leaf: any cl_ui tag works with any cl_kit tag. After a look change, bump both apps within a day.
- A settings label is never cut (operator, 2026-12-13): no `lineLimit(1)` or fixed width on a label (`SRow` wraps it); a value
  with a tooltip may be cut, a label may not. A label drawn some other way carries `cutLabelWatch(_:font:)`, which the apps'
  checks read with `collectingCutLabels`; the gallery proves the detector.
- Plain meaning: this is the look, not a kit. Logic, rules and state live in cl_kit or in the app; a chat, a model or a
  preference never comes here.
