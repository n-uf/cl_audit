# cl_ui

> [!CAUTION]
> ## Not yet stable
>
> **cl_ui is young and still changing. Its types and functions are not final, and any release may change them.**
>
> Version numbers are dates (YY.M.R), not semantic versions. Read the [CHANGELOG](CHANGELOG.md) before moving an app to a
> newer tag.

The look shared by [cl_audit](https://github.com/n-uf/cl_audit) and [cl_quick](https://github.com/n-uf/cl_quick): the faces
(Std, Black, Silver) as tokens, the shapes, lights, keys, wells and displays drawn from them, the settings parts built on
those (`SCard`, `SRow`, `SSwitch`, `SField`…), and plain meters. It imports no cl_kit module and no app, names no app,
and holds no preferences, files, processes or logging. A piece that needs to know about accounts, profiles, levels or
addresses takes a slot or a plain value; the app supplies it. Source only, no third-party packages, no prebuilt binaries.

## The libraries

| Library | What it is | Imports |
|---|---|---|
| `CLUITokens` | The look as values: `Face`, `FaceTheme`, the space, corner, type and motion scales, `LevelPalette`, `HatchSpec`, `TokenColor`, `IdentityBadgeSpec` and its layout, `UsageMeterValue`; and `IdentityBadgePainter` and `MeterPainter`, which draw into a `CGContext`. Links into a plug-in that has no SwiftUI. | AppKit, CoreGraphics, CoreText, Foundation |
| `CLUI` | The look as views, in four folders: `Surfaces`, `Primitives`, `Controls`, `Meters`. Brings `CLUITokens` with it. | SwiftUI, AppKit, Foundation |
| `cl_ui` | `CLUI` under the name the apps already import. | |

A face is put on a window with `.face(.black)`. It follows the person's settings by itself: Increase contrast gives every face
stronger outlines, plain plates and print at 4.5:1 or more; Reduce motion stops everything that moves.

```swift
import cl_ui

SCard(title: "Alerts") {
    SRow(label: "Sound", first: true) { SSwitch(isOn: $sound, on: "with the alert", off: "silent") }
}
.face(.std)
```

An AppKit drawing reads the same tokens: `FaceTheme.of(.std).ink.text.nsColor`, `LevelPalette.cgColor(.amber, role: .tile)`,
`HatchSpec.stale(light: false).fill(path)`.

A badge says whose something is: by a colour, by letters or a symbol, and by a marker for the provider where there is more than one.
Its letters are black or white, whichever reads best on the colour.

```swift
let pip = IdentityProviderPip(label: "First", tint: .hex(0x14b8a6), glyph: "sparkles")
IdentityBadgeView(IdentityBadgeSpec(name: "Work laptop", tint: .hex(0x6366f1), providerPip: pip.shown(providers: 2)))   // WL
IdentityBadgeView(IdentityBadgeSpec(name: "Work laptop", style: .usageTile, tint: .hex(0x6366f1))) { MyUsagePicture() }
```

Where there is no SwiftUI (a Dock tile, a menu item, a menu bar item, a widget's picture) the same badge and the same meter are painted
into a `CGContext`, on any thread. The badge grows with its place. `flipped`: y runs down in the context.

```swift
let theme = FaceTheme.of(.std, highContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
IdentityBadgePainter.draw(badge, theme: theme, in: ctx, rect: CGRect(x: 8, y: 56, width: 64, height: 64))
MeterPainter.draw(UsageMeterValue(name: "Week", percent: 62, tone: .amber, elapsed: 40), theme: theme, in: ctx, rect: CGRect(x: 8, y: 12, width: 112, height: 9))
menuItem.image = IdentityBadgePainter.image(badge, theme: theme)
```

## Build

macOS 13 or later on Apple silicon, Xcode's Swift toolchain, Swift 6 language mode.

```bash
scripts/lint.sh             # what the sources may import and must not contain, no key or personal path anywhere; needs no Mac
scripts/check-package.sh    # swift build, swift test, every library safe for an app extension, CLUITokens free of SwiftUI
scripts/gallery.sh          # draws every main control in every face into .work/gallery/out, and the bench into .work/gallery/bench
```

The bench draws every control in 120 looks (three faces, two contrasts, five states, four widths) and judges them: no label is
cut, nothing moves more than half a point when a state changes, every control has a name for a screen reader, words reach
WCAG AA (4.5:1) with Increased Contrast and without, and with it outlines and lamps reach 3:1. All three scripts run in CI (`.github/workflows/gallery.yml`); `nuf.yaml` runs the lint on Linux.

## Use it in an app

As a package, by path: `.package(path: "Vendor/cl_ui-<tag>")` and the product `cl_ui` (or `CLUITokens` alone for a plug-in).

Or built by the app's own script, which sources `scripts/modules.sh` from its vendored copy and calls `ui_build OUT [flags]` and
`ui_link OUT` (see the file's header). Either way each app copies one tag into its repository and moves to a newer tag when it's
ready:

```bash
scripts/vendor.sh ui v26.12.1   # in the app: copies the tag into Vendor/cl_ui-v26.12.1/ and points the build at it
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
