# cl_ui

> [!CAUTION]
> ## Not yet stable
>
> **cl_ui is young and still changing. Its types and functions are not final, and any release may change them.**
>
> Version numbers are dates (YY.M.R), not semantic versions. Read the [CHANGELOG](CHANGELOG.md) before moving an app to a
> newer tag.

The look shared by [cl_audit](https://github.com/n-uf/cl_audit) and [cl_quick](https://github.com/n-uf/cl_quick): the faces
(Std, Black, Silver) as tokens, the shapes, lights, keys, wells and displays drawn from them, and the settings parts built on
those (`SCard`, `SRow`, `SSwitch`, `SField`…). SwiftUI and AppKit only: it imports no cl_kit module and no app, names no app,
and holds no preferences, files, processes or logging. A piece that needs to know about accounts, profiles, levels or
addresses takes a slot or a plain value; the app supplies it. Source only: each app copies a tagged release into its own
repository, builds it in with `swiftc` and ships it in its own release. No prebuilt binaries are published.

## Build

macOS 13 or later on Apple silicon, Xcode's Swift toolchain (Swift 5 language mode). No SwiftPM or Xcode project: cl_ui is a
static library built with `swiftc`, as the apps build it.

```bash
scripts/gallery.sh        # builds cl_ui and the gallery and draws every main control in every face into .work/gallery/out
```

The same script runs in CI (`.github/workflows/gallery.yml`) on every pull request and push to main.

An app's own build sources `scripts/modules.sh` from its vendored copy and calls `ui_build OUT [flags]` and `ui_link OUT`
(see the file's header). `ui_build` lints first: what cl_ui may import and must not contain is in [CLAUDE.md](CLAUDE.md).

## Use it in an app

Each app copies one tag into its repository and moves to a newer tag when it's ready:

```bash
scripts/vendor.sh ui v26.12.0   # in the app: copies the tag into Vendor/cl_ui-v26.12.0/ and points the build at it
```

- The copy is never edited in the app. A change is a pull request here, then a new tag, then `vendor.sh ui <new tag>` in each
  app that wants it. Every app build checks that the copy is exactly its tag.
- To try a change before it has a tag: `CL_UI_LOCAL=<a cl_ui worktree>` in the app's shell builds the app against that
  checkout instead. The app prints `cl_ui: LOCAL …`, and refuses to install or release until the variable is unset.
- cl_ui is a leaf: any cl_ui tag works with any cl_kit tag, and the two apps may sit on different tags for a while.

## Versions and release

Calendar versions `YY.M.R`, tagged `vYY.M.R` (`R` restarts each month). A release is a pull request that sets `VERSION` and
adds a CHANGELOG entry; once it is merged, `scripts/release.sh` checks that the gallery is green and the entry is there, and tags
main `v<VERSION>`. Tags are never moved or reused. cl_ui has no releases of its own beyond its tags.

## Licence

[PolyForm Perimeter 1.0.1](LICENSE), as cl_kit, cl_audit and cl_quick.
