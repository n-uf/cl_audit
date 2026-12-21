# Vendored: cl_kit and cl_ui, shared with cl_quick

Two libraries are copied in, each as a tag exactly as the library has it (without its own `.github/`), and each named by a one-line
pin file: `<tag> <commit> <hash>` (the hash is of every file in the copy, which `scripts/vendor.sh --check` compares). `scripts/modules.sh`
builds from the folders the pins name.

## cl_kit, the modules (logic)

`cl_kit-<tag>/` is a tagged release of [n-uf/cl_kit](https://github.com/n-uf/cl_kit). `CL_KIT` is its pin.

| Folder | Module | Layer |
| --- | --- | --- |
| `Core/` | ProfileCore | Foundation only; imports nothing of ours. The app, the widget and the checks import it |
| `Run/` | Runs | Foundation only; the one runner, the cleaned environment, the process table. The widget doesn't link it |
| `Auth/` | ClaudeAuth | imports ProfileCore and Runs: one folder's Claude Code sign-in, ClaudeSignIn and the read-only Keychain read (`Keychain.swift`) |
| `Privacy/` | AddressPrivacy | Foundation, AppKit, CoreImage, Combine and SwiftUI; imports nothing of ours: how an account address is hidden on screen (a fixed blurred stand-in, "hidden address"). The app links it; the widget doesn't |

Until 26.11.70 these were cl_audit's own `Core/`, `Run/` and `Auth/`; their history is in cl_kit.

## cl_ui, the look

`cl_ui-<tag>/` is a tagged release of [n-uf/cl_ui](https://github.com/n-uf/cl_ui). `CL_UI` is its pin.

| Folder | Module | What it holds |
| --- | --- | --- |
| `Sources/` | cl_ui | the look: the faces as tokens, the shapes, lights, keys, wells and displays, the settings parts. SwiftUI, AppKit and Foundation only; imports nothing of ours; names no app |
| `Gallery/` | | a program that draws every main control in every face (`Checks/run.sh gallery`) |

The app builds it with cl_ui's own recipe (`scripts/modules.sh` in the copy: `ui_build`, `ui_link`), linted first. Until it moved out (stage L4 of the shared UI design) it was cl_audit's own `Modules/cl_ui/`; its history up to then is in this repository.

## The rule

**Never edit these files here.** A change is a pull request to cl_kit or cl_ui, then a new tag there, then here:

```bash
scripts/vendor.sh kit v26.11.2   # copies the tag, removes the old folder, rewrites CL_KIT; then commit Vendor/ (`vendor.sh v26.11.2` is the same)
scripts/vendor.sh ui v26.12.1    # the same for cl_ui and CL_UI
scripts/vendor.sh --check        # each copy is exactly what its pin recorded (a hash; offline, under a second); every build runs it
scripts/vendor.sh --check-remote # and each tag still names the recorded commit and is exactly the copy (network)
```

To try a cl_ui change before it has a tag, point the build at a cl_ui worktree instead of the copy: `CL_UI_LOCAL=<worktree> ./build.sh --no-install`
(or the checks). It prints `cl_ui: LOCAL <path> <describe>`; `./build.sh` won't install and `scripts/release.sh` won't release while it is set,
and `--check` leaves the copy out meanwhile. Nothing that gets committed changes, so a path can't be committed by accident.

`build.sh` and `Checks/run.sh` build the three with `Auth/Keychain.swift` (cl_audit reads the Keychain, read only), and
AddressPrivacy (`build_privacy` in `scripts/modules.sh`: cl_kit's `kit_build_privacy`; `privacy_link` its link flags), and cl_ui
(`build_ui`: cl_ui's `ui_build`; its flags come with `local_modules_link`).
`Checks/run.sh kit` runs cl_kit's own suites on the copy (`cl_kit-<tag>/Checks/run.sh`), AddressPrivacy's among them.

## agent-usage, the usage logic (a built library)

`agent-usage-<tag>/` holds a release of [n-uf/agent-usage](https://github.com/n-uf/agent-usage) (Rust): `agent_usage.h` and `module.modulemap`
are committed; `libagent_usage.a` (about 21 MB) is not (it is in `.gitignore`). `AGENT_USAGE` is its pin: `<tag> <sha256 of the library> <sha256 of the
header> <sha256 of the module map>`. `scripts/vendor.sh usage` fetches the library from that tag's release the first time and checks its sha256
(`AGENT_USAGE_LIB=<path to a built libagent_usage.a>` takes a local build instead, checked the same); `scripts/vendor.sh --check usage` verifies the folder
offline. Every build and every check run does this before linking. Only the app and the check programs link it, never the widget or the Dock tile plug-in.
