# Vendored: cl_kit and cl_ui, shared with cl_quick

Two libraries are copied in, each as a tag exactly as the library has it (without its own `.github/`), and each named by a one-line
pin file: `<tag> <commit> <hash>` (the hash is of every file in the copy, which `scripts/vendor.sh --check` compares). `scripts/modules.sh`
builds from the folders the pins name.

## cl_kit, the modules (logic)

`cl_kit-<tag>/` is a tagged release of [n-uf/cl_kit](https://github.com/n-uf/cl_kit). `CL_KIT` is its pin.

| Folder | Module | Layer |
| --- | --- | --- |
| `Core/` | ProfileCore | Foundation only; imports nothing of ours. Every program of cl_audit's links it, the Dock tile plug-in and the Dock icon apps too |
| `SafeFS/` | SafeFS | files read and replaced whole in an open folder, never through a link; what a set of files takes on the disk |
| `Run/` | Runs | the one runner, the cleaned environment, the process table. The app alone |
| `Auth/` | ClaudeAuth | one folder's Claude Code sign-in and ClaudeSignIn. It reads no Keychain: that is cl_audit's `Sources/Keychain.swift`. The app alone |
| `Hooks/` | ClaudeHooks | Waiting on you: the helper, its log and Claude Code's settings. The app alone |
| `Net/` | SafeNet | https requests that keep nothing: a capped reply, redirects only as the caller allows, the process's shared URL cache off. It holds no token. AppLifecycle imports it, for the update check |
| `Lifecycle/` | AppLifecycle | the wait before anything is asked of an app in the Trash, and an ordered removal behind a closed gate. The app, and the wait in the Dock icon apps |
| `Exchange/` | AgentUsageExchange | the readings programs of one user share, over agent-usage's library. The app alone |
| `Direct/` | AgentUsageDirect | a credential that can't be printed, and agent-usage's rules and reader as Swift types. The app alone |
| `Privacy/` | AddressPrivacy | how an account address is hidden on screen (a fixed blurred stand-in, "hidden address"). The app and the widget |
| `MenuRows/` | MenuRows | a menu's account row. The app and the widget (through audit_ui) |

cl_audit needs cl_kit and cl_ui 2.0 or later; `scripts/modules.sh` stops with a line saying so for an older pin. Until 26.11.70 these were cl_audit's own `Core/`, `Run/` and `Auth/`; their history is in cl_kit.

## cl_ui, the look

`cl_ui-<tag>/` is a tagged release of [n-uf/cl_ui](https://github.com/n-uf/cl_ui). `CL_UI` is its pin.

| Folder | Module | What it holds |
| --- | --- | --- |
| `Sources/CLUITokens/` | CLUITokens | the look as values: the level colours, the hatch, the faces' tokens. No SwiftUI, so the Dock tile plug-in and the Dock icon apps can link it |
| `Sources/CLUI/` | CLUI | the views over it: the shapes, lights, keys, wells and displays, the settings parts. SwiftUI, AppKit and Foundation only; imports nothing of ours; names no app |
| `Sources/cl_ui/` | cl_ui | CLUI under its old name (the gallery imports it); nothing here does |
| `Gallery/` | | a program that draws every main control in every face (`Checks/run.sh gallery`) |

The app builds it with the pieces of cl_ui's own recipe (`scripts/modules.sh` in the copy), linted first. Until it moved out (stage L4 of the shared UI design) it was cl_audit's own `Modules/cl_ui/`; its history up to then is in this repository.

## The rule

**Never edit these files here.** A change is a pull request to cl_kit or cl_ui, then a new tag there, then here:

```bash
scripts/vendor.sh kit v26.11.2   # copies the tag, removes the old folder, rewrites CL_KIT; then commit Vendor/ (`vendor.sh v26.11.2` is the same)
scripts/vendor.sh ui v26.12.1    # the same for cl_ui and CL_UI
scripts/vendor.sh --check        # each copy is exactly what its pin recorded (a hash; offline, under a second); every build runs it
scripts/vendor.sh --check-remote # and each tag still names the recorded commit and is exactly the copy (network)
```

To try a change to one of them before it has a tag, point the build at a checkout instead of the copy: `CL_KIT_LOCAL=<cl_kit checkout>`,
`CL_UI_LOCAL=<cl_ui checkout>`, or both, before `./build.sh --no-install` or the checks. Each prints `cl_kit: LOCAL <path> <describe>`;
`./build.sh` won't install and `scripts/release.sh` won't release while one is set, and `--check` leaves that copy out meanwhile. Nothing
that gets committed changes, so a path can't be committed by accident. (`Checks/run.sh kit` then runs that checkout's suites, in it.)

`scripts/modules.sh` says which function builds and links what. `Checks/run.sh kit` runs cl_kit's own suites on the copy (`cl_kit-<tag>/Checks/run.sh`), AddressPrivacy's among them.

## agent-usage, the usage logic (a built library)

`agent-usage-<tag>/` holds a release of [n-uf/agent-usage](https://github.com/n-uf/agent-usage) (Rust), in its consumer variant (the shared
readings and the direct read's rules; the release's `libagent_usage-mac-consumer.a`): `agent_usage.h` and `agent_usage_direct.h` are committed;
the library, `libagent_usage.a` in the folder, is not (it is in `.gitignore`). `AGENT_USAGE` is its pin: `<tag> <sha256 of the library>
<sha256 of agent_usage.h> <sha256 of agent_usage_direct.h>`. `scripts/vendor.sh usage` fetches the library from that tag's release the first
time and checks its sha256 (`AGENT_USAGE_LIB=<path to a built one>` takes a local build instead, checked the same); `scripts/vendor.sh --check
usage` verifies the folder offline. Every build and every check run does this before linking, and compares the headers with the ones cl_kit
was compiled against (its `CAgentUsageDirect/`): the two pins must match. (A tag from before the consumer variant, as v0.2.0, has a module map
in the second header's place; `scripts/vendor.sh` still checks it, and the build stops with a line asking for a newer one.)

Only the app and the check programs link it, never the widget, the Dock tile plug-in or the Dock icon apps (`scripts/app-report.sh`).
`AGENT_USAGE_LOCAL=<a folder with a built one>` builds against that instead, for a try, as above.
