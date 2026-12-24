# Modules

cl_audit's own internal modules, one folder each (`Modules/<name>/*.swift`), built as static libraries before the app by
the generic recipe in `scripts/modules.sh` (`build_module`), in the order of its `module_order`:

- `audit_ui`: the screens, all of them (see `CLAUDE.md`); it may import cl_ui's `CLUI` and `CLUITokens` and the kit's
  ProfileCore (whose `Feed` carries a live value), AddressPrivacy and MenuRows. The build's UI guard, `scripts/ui-guard.sh`, fails on any
  view type or SwiftUI import in `Sources/`.

The look library, cl_ui, is not here: it is its own repository, [n-uf/cl_ui](https://github.com/n-uf/cl_ui), vendored in
`Vendor/cl_ui-<tag>/` like the kit (its controls in every face: `Checks/run.sh gallery`). It is three modules: `CLUITokens` (the look
as values, no SwiftUI: what the Dock tile plug-in and the Dock icon apps link), `CLUI` (the views over it) and `cl_ui`, which only
passes `CLUI` on under its old name.

- Each module is linted before it compiles: `module_rules` in `scripts/modules.sh` says what it may import and what it must
  not contain. A folder with no rules there, or not in `module_order`, fails the build. (cl_ui is linted by its own recipe,
  `ui_lint` in its `scripts/modules.sh`.)
- Each module is skipped while nothing it's built from changed: its content stamp (sources, flags, the recipe — the target,
  `scripts/modules.sh`, the kit's and cl_ui's `modules.sh` — `swiftc --version`, the stamps of what it imports) sits beside its
  library in `build/modules/` (the app) and `Checks/.work/kit-modules/` (the checks, built at `-Onone -enable-testing`, so
  a suite reaches internals with `@testable import`). cl_ui is stamped and built into the same folders.
- They are compiled in the Swift 6 mode. For the app each is compiled as a whole and for size (`ship_flags`), which makes it one object
  that is linked whole; the widget draws one screen, so it links a copy of its own, compiled file by file (`build/modules/widget/`).
  Only what the app or the widget uses is `public`: the rest is the module's own, which the compiler can then leave out.
- A module whose folder is deleted loses its stamp and library there at the next build, so nothing compiles against it.
- `./build.sh --clean` and `Checks/run.sh --clean` remove those folders first, so every module is compiled again.
- A module imports only what's below it (cl_ui, the kit's modules), never the app: the app imports the modules.
