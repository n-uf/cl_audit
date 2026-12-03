# Modules

cl_audit's own internal modules, one folder each (`Modules/<name>/*.swift`), built as static libraries before the app by
the generic recipe in `scripts/modules.sh` (`build_module`), in the order of its `module_order`. None yet: the look
library (`cl_ui`) and the screens (`cl_audit_ui`) come here in later stages of the shared UI design.

- Each module is linted before it compiles: `module_rules` in `scripts/modules.sh` says what it may import and what it must
  not contain. A folder with no rules there, or not in `module_order`, fails the build.
- Each module is skipped while nothing it's built from changed: its content stamp (sources, flags, `swiftc --version`, the
  stamps of what it imports) sits beside its library in `build/modules/` (the app) and `Checks/.work/kit-modules/` (the
  checks, built at `-Onone -enable-testing`, so a suite reaches internals with `@testable import`).
- A module imports only what's below it, never the app: the app imports the modules.
