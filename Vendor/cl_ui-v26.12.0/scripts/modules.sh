# cl_ui's one module, built from source as a static library. Sourced (bash) by scripts/gallery.sh and by each app that vendors
# cl_ui (its own scripts/modules.sh sources the vendored copy's file, as it does cl_kit's):
#
#   cl_ui   Sources/*.swift   the look of the cl_* apps: tokens, shapes, controls, settings parts. SwiftUI, AppKit and Foundation
#                             only; imports nothing of ours; names no app; no preferences, files, processes or logging
#
#   ui_build OUT [swiftc flags...]     lints Sources/, then builds cl_ui into OUT (libcl_ui.a and cl_ui.swiftmodule). -O, -Onone and
#                                      -enable-testing are the caller's
#   ui_link OUT                        prints the flags that link it (with its frameworks), one per line
#   ui_sources                         prints the sources, one path per line
#   ui_lint                            what cl_ui may import and must not contain (CLAUDE.md); ui_build runs it first
#
# Swift 5 language mode, macOS 13 (the apps' target), arm64, built as an app extension may use it (-application-extension).
# Needs $ui_root only if this file isn't in <cl_ui>/scripts/. An app points it at a vendored copy (Vendor/cl_ui-<tag>) or, while
# CL_UI_LOCAL is set, at a cl_ui worktree: this file doesn't know which.

ui_root="${ui_root:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
ui_target="arm64-apple-macos13.0"

ui_sources() {
  local f
  for f in "$ui_root"/Sources/*.swift; do
    [ -e "$f" ] && printf '%s\n' "$f"
  done
  return 0
}

# What may be imported, and what no source line may match (comments left out): the rules in CLAUDE.md, the same ones cl_audit's
# build checked the module with before it moved here.
ui_imports="SwiftUI AppKit Foundation"
ui_plumbing='UserDefaults|@AppStorage|FileManager|(^|[^A-Za-z_.])Process[ (.]|NSWorkspace|NotificationCenter'
# check flags (#if CL_AUDIT_CHECKS...) and app words, NSApp, logging
ui_deny="$ui_plumbing|(^|[^A-Za-z_])NSApp([^A-Za-z_]|$)|NSLog|os_log|Logger\\(|^[[:space:]]*#if[[:space:]].*(CL_AUDIT|CL_QUICK|STAGE3)|cl_audit|cl_quick|UsageDock"

ui_lint() {
  local bad=0 f line mod files=()
  while IFS= read -r f; do files+=("$f"); done < <(ui_sources)    # (a path may hold a space: no word splitting)
  for f in ${files[@]+"${files[@]}"}; do
    while IFS= read -r line; do
      mod="$(printf '%s\n' "$line" | sed -E 's/^[[:space:]]*(@testable[[:space:]]+)?import[[:space:]]+(class |struct |enum |protocol |func |var |let |typealias )?([A-Za-z_][A-Za-z0-9_]*).*/\3/')"
      case " $ui_imports " in *" $mod "*) ;; *) echo "cl_ui: ${f#"$ui_root"/} imports $mod, which cl_ui may not" >&2; bad=1 ;; esac
    done < <(grep -E '^[[:space:]]*(@testable[[:space:]]+)?import[[:space:]]' "$f")
    # comments left out, whole-line and trailing ("// …" to the line's end; a "//" inside a string cuts it short too, which
    # only ever hides a match)
    if sed -E 's|//.*$||' "$f" | grep -nE "$ui_deny" >/dev/null; then
      sed -E 's|//.*$||' "$f" | grep -nE "$ui_deny" | sed "s|^|cl_ui: ${f#"$ui_root"/}:|" | head -20 >&2
      bad=1
    fi
  done
  [ "$bad" = 0 ] || { echo "cl_ui: the lint failed (scripts/modules.sh, CLAUDE.md)" >&2; return 1; }
}

ui_build() {
  local out="$1"; shift
  local srcs=() f
  while IFS= read -r f; do srcs+=("$f"); done < <(ui_sources)
  [ "${#srcs[@]}" -gt 0 ] || { echo "ui_build: no sources in $ui_root/Sources" >&2; return 1; }
  ui_lint || return 1
  mkdir -p "$out"
  rm -f "$out/libcl_ui.a"
  swiftc -swift-version 5 -parse-as-library -target "$ui_target" -application-extension "$@" -module-name cl_ui \
    -emit-module -emit-module-path "$out/cl_ui.swiftmodule" -emit-library -static -o "$out/libcl_ui.a" "${srcs[@]}" || return 1
}

ui_link() { printf '%s\n' -I "$1" -L "$1" -lcl_ui -framework AppKit -framework SwiftUI; }
