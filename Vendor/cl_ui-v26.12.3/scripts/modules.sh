# cl_ui's modules, built from source as static libraries. Sourced (bash) by scripts/gallery.sh and by each app that vendors
# cl_ui (its own scripts/modules.sh sources the vendored copy's file, as it does cl_kit's):
#
#   CLUITokens   Sources/CLUITokens/   the look as values: faces, scales, level colours, stripes, and the badge and the meter drawn into a
#                                      CGContext. AppKit, CoreGraphics, CoreText and Foundation only, no SwiftUI, so a Dock tile plug-in
#                                      can link it alone
#   cl_ui        Sources/CLUI/         the look as views: shapes, controls, settings parts, meters. SwiftUI, AppKit and Foundation,
#                                      over CLUITokens (which it re-exports). SwiftPM calls this module CLUI and has a cl_ui that
#                                      re-exports it; here it is built under the name the apps import
#
# Neither imports anything of ours, names an app, or has preferences, files, processes or logging.
#
#   ui_build OUT [swiftc flags...]     lints Sources/, then builds both into OUT (libCLUITokens.a, libcl_ui.a and their .swiftmodule
#                                      files). -O, -Onone and -enable-testing are the caller's
#   ui_link OUT                        prints the flags that link them (with their frameworks), one per line
#   ui_tokens_build OUT [flags...]     builds CLUITokens alone
#   ui_tokens_link OUT                 prints the flags that link CLUITokens alone, one per line: no SwiftUI among them
#   ui_sources                         prints the sources of both, one path per line
#   ui_lint                            what cl_ui may import and must not contain (CLAUDE.md); ui_build runs it first. Needs no Mac
#
# Swift 6 language mode, macOS 13 (the apps' target), arm64, built as an app extension may use it (-application-extension).
# Needs $ui_root only if this file isn't in <cl_ui>/scripts/. An app points it at a vendored copy (Vendor/cl_ui-<tag>) or, while
# CL_UI_LOCAL is set, at a cl_ui worktree: this file doesn't know which.

ui_root="${ui_root:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
ui_target="arm64-apple-macos13.0"

_ui_files() { find "$ui_root/Sources/$1" -type f -name '*.swift' | LC_ALL=C sort; }
ui_sources() { _ui_files CLUITokens; _ui_files CLUI; }

# What each folder may import, and what no source line may match (comments left out): the rules in CLAUDE.md.
ui_imports="SwiftUI AppKit Foundation CLUITokens"
ui_token_imports="AppKit CoreGraphics CoreText Foundation"
ui_plumbing='UserDefaults|@AppStorage|FileManager|(^|[^A-Za-z_.])Process[ (.]|NSWorkspace|NotificationCenter'
# check flags (#if CL_AUDIT_CHECKS...) and app words, NSApp, logging, and SwiftUI's private seam for Reduce motion (the tests' alone)
ui_deny="$ui_plumbing|_accessibilityReduceMotion|(^|[^A-Za-z_])NSApp([^A-Za-z_]|$)|NSLog|os_log|Logger\\(|^[[:space:]]*#if[[:space:]].*(CL_AUDIT|CL_QUICK|STAGE3)|cl_audit|cl_quick|UsageDock"
# which macOS this is: asked in one file only
ui_version_asks='#available|#unavailable|@available'
ui_version_file="Sources/CLUI/Primitives/CLWindowChrome.swift"

# _ui_code FILE: the file with its comments blanked, whole-line and trailing ("// …" to the line's end; a "//" inside a string cuts it
# short too, which only ever hides a match)
_ui_code() { sed -E 's|//.*$||' "$1"; }

# _ui_deny FILE PATTERN: prints the file's code lines that match, and fails if there are any
_ui_deny() {
  local hits; hits="$(_ui_code "$1" | grep -nE "$2")" || return 0
  printf '%s\n' "$hits" | head -20 | sed "s|^|cl_ui: ${1#"$ui_root"/}:|" >&2
  return 1
}

ui_lint() {
  local bad=0 f rel line mod allowed n=0
  while IFS= read -r f; do
    n=$((n + 1)); rel="${f#"$ui_root"/}"
    case "$rel" in
      Sources/CLUITokens/*) allowed="$ui_token_imports" ;;
      Sources/cl_ui/*) allowed="CLUI" ;;
      *) allowed="$ui_imports" ;;
    esac
    # an import, whatever attribute or access level is before it (@_exported, @testable, public)
    while IFS= read -r line; do
      mod="$(printf '%s\n' "$line" | sed -E 's/^.*(^|[[:space:]])import[[:space:]]+(class |struct |enum |protocol |func |var |let |typealias )?([A-Za-z_][A-Za-z0-9_]*).*/\3/')"
      case " $allowed " in *" $mod "*) ;; *) echo "cl_ui: $rel imports $mod, which it may not" >&2; bad=1 ;; esac
    done < <(_ui_code "$f" | grep -E '^[[:space:]]*(@[A-Za-z_]+(\([^)]*\))?[[:space:]]+)*((public|package|internal|fileprivate|private)[[:space:]]+)?import[[:space:]]')
    _ui_deny "$f" "$ui_deny" || bad=1
    case "$rel" in Sources/CLUITokens/*) _ui_deny "$f" 'SwiftUI' || bad=1 ;; esac
    [ "$rel" = "$ui_version_file" ] || _ui_deny "$f" "$ui_version_asks" || bad=1
  done < <(find "$ui_root/Sources" -type f -name '*.swift' | LC_ALL=C sort)
  [ "$n" -gt 0 ] || { echo "cl_ui: no sources under $ui_root/Sources" >&2; bad=1; }
  [ "$bad" = 0 ] || { echo "cl_ui: the lint failed (scripts/modules.sh, CLAUDE.md)" >&2; return 1; }
}

# _ui_module NAME FOLDER OUT [flags...]
_ui_module() {
  local name="$1" folder="$2" out="$3"; shift 3
  local srcs=() f
  while IFS= read -r f; do srcs+=("$f"); done < <(_ui_files "$folder")    # (a path may hold a space: no word splitting)
  [ "${#srcs[@]}" -gt 0 ] || { echo "ui_build: no sources in $ui_root/Sources/$folder" >&2; return 1; }
  mkdir -p "$out"
  rm -f "$out/lib$name.a"
  swiftc -swift-version 6 -parse-as-library -target "$ui_target" -application-extension "$@" -module-name "$name" -I "$out" \
    -emit-module -emit-module-path "$out/$name.swiftmodule" -emit-library -static -o "$out/lib$name.a" "${srcs[@]}" || return 1
}

ui_tokens_build() { ui_lint || return 1; _ui_module CLUITokens CLUITokens "$@"; }

ui_build() {
  ui_lint || return 1
  _ui_module CLUITokens CLUITokens "$@" && _ui_module cl_ui CLUI "$@"
}

ui_tokens_link() { printf '%s\n' -I "$1" -L "$1" -lCLUITokens -framework AppKit; }
ui_link() { printf '%s\n' -I "$1" -L "$1" -lcl_ui -lCLUITokens -framework AppKit -framework SwiftUI; }
