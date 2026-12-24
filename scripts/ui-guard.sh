#!/usr/bin/env bash
# The UI guard: Sources/ holds no UI at all. Every view, panel, window and menu class is in the UI module (Modules/audit_ui/); the
# app hands it values and closures. Run by build.sh before it compiles; Checks/uiguard.sh proves it. It fails on
#   - a view type in Sources/: a SwiftUI View, ViewModifier, Shape, Layout, GeometryEffect, Transition, Scene, Commands,
#     ToolbarContent, PreviewProvider, one of SwiftUI's style protocols (ButtonStyle, ToggleStyle ...) or an
#     NSViewRepresentable; a subclass of an AppKit view, panel, window, menu, button, control, text view, slider ... or of a
#     CALayer; a subclass of any of those that is itself found here or in the UI module, a `protocol P: View` and its
#     conformers; declared, or given to a type in an extension (scripts/swift-scan.awk does the reading);
#   - a file in Sources/ that imports SwiftUI, in any form;
#   - a scripts/ui-legacy.txt: the list of views Sources/ was once allowed. It is gone, and nothing is allowed again.
# There is no list of exceptions and no way to add one. Hosting a view of the module (NSHostingController(rootView:)) is no view type.
#   scripts/ui-guard.sh             check the tree; exit 1 on any of the above
#   scripts/ui-guard.sh --root DIR  a tree other than this repo (the check's planted copy)
#   scripts/ui-guard.sh --list      print what Sources/ holds, one entry per line (nothing, in a tree that passes)
# UI_GUARD_MAIN, which named the main to compare the old list with, changes nothing: a branch is judged by its own tree alone, whether
# or not that main still has the list.
# Not scanned: Widget/WidgetViews.swift and DockTile/ (see CLAUDE.md).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd -P)"
list=0
while [ $# -gt 0 ]; do
  case "$1" in
    --list) list=1 ;;
    --root) root="$(cd "$2" && pwd -P)"; shift ;;
    *) echo "usage: ui-guard.sh [--list] [--root DIR]" >&2; exit 64 ;;
  esac
  shift
done
. "$here/ui-module.sh"
export LC_ALL=C
[ -d "$root/Sources" ] || { echo "ui-guard: no Sources/ in $root" >&2; exit 1; }

# the Swift files below DIR, one path a line
swift_files() { [ ! -d "$1" ] || find "$1" -type f -name '*.swift' | sort; }
# what a tree's files hold: `type <path> Name` and `file <path>` lines, sorted. VIEWS: names that are view types already
scan() {   # DIR [VIEWS]
  local files=() f
  while IFS= read -r f; do files+=("$f"); done < <(swift_files "$1")
  [ ${#files[@]} -gt 0 ] || return 0
  awk -v mode=scan -v root="$root/" -v views="${2:-}" -f "$here/swift-scan.awk" "${files[@]}" | sort -u
}

# (a subclass of one of the module's own AppKit classes is a view type as well)
views="$(scan "$root/$ui_module_dir" | awk '$1 == "type" { sub(/#.*/, "", $3); printf "%s ", $3 }')"
current="$(scan "$root/Sources" "$views")"
[ "$list" = 1 ] && { [ -z "$current" ] || cut -d' ' -f2- <<< "$current"; exit 0; }

red=0
if [ -n "$current" ]; then
  echo "ui-guard: New UI goes in $ui_module_dir/ (module $ui_module_name), not Sources/. See CLAUDE.md." >&2
  while read -r kind file name; do
    case "$kind" in
      type) echo "  view type $name in $file" >&2 ;;
      file) echo "  $file imports SwiftUI (SwiftUI belongs in $ui_module_dir/)" >&2 ;;
    esac
  done <<< "$current"
  echo "  (Sources/ holds none, and there is no list to add to: put the view in $ui_module_dir/ and take it in with import $ui_module_name)" >&2
  red=1
fi
if [ -e "$root/scripts/ui-legacy.txt" ]; then
  echo "ui-guard: scripts/ui-legacy.txt is back: Sources/ holds no UI, so nothing can be listed as allowed. Delete it." >&2
  red=1
fi
[ "$red" = 0 ] || exit 1
echo "ui-guard: ok (Sources/ holds no UI: 0 view types, 0 SwiftUI files)"
