#!/usr/bin/env bash
# The UI guard: Sources/ and Agent/ hold no UI at all. Every view, panel, window and menu class is in the UI module (Modules/audit_ui/);
# the app and the agent hand it values and closures. Run by build.sh before it compiles; Checks/uiguard.sh proves it. It fails on
#   - a view type in Sources/ or Agent/: a SwiftUI View, ViewModifier, Shape, Layout, GeometryEffect, Transition, Scene, Commands,
#     ToolbarContent, PreviewProvider, one of SwiftUI's style protocols (ButtonStyle, ToggleStyle ...) or an
#     NSViewRepresentable; a subclass of an AppKit view, panel, window, menu, button, control, text view, slider ... or of a
#     CALayer, or of a framework's own view (WK*View, PDF*View, MTK*View, SCN*View, SK*View, AV*View, QL*View); a subclass of
#     any of those that is itself found here or in the UI module, a `protocol P: View` and its conformers; declared, or given
#     to a type in an extension (scripts/swift-scan.awk does the reading);
#   - a file in Sources/ or Agent/ that imports SwiftUI, in any form;
#   - a scripts/ui-legacy.txt: the list of views Sources/ was once allowed. It is gone, and nothing is allowed again.
# There is no list of exceptions and no way to add one. Hosting a view of the module (NSHostingController(rootView:)) is no view type.
# It fails closed: a directory that is missing or can't be read in full, or holds no .swift file, is no pass.
#   scripts/ui-guard.sh             check the tree; exit 1 on any of the above
#   scripts/ui-guard.sh --root DIR  a tree other than this repo (the check's planted copy)
#   scripts/ui-guard.sh --list      print what Sources/ and Agent/ hold, one entry per line (nothing, in a tree that passes)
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
    --root) [ $# -ge 2 ] || { echo "usage: ui-guard.sh [--list] [--root DIR]" >&2; exit 64; }; root="$(cd "$2" && pwd -P)"; shift ;;
    *) echo "usage: ui-guard.sh [--list] [--root DIR]" >&2; exit 64 ;;
  esac
  shift
done
. "$here/ui-module.sh"
export LC_ALL=C
for d in Sources Agent; do [ -d "$root/$d" ] || { echo "ui-guard: no $d/ in $root" >&2; exit 1; }; done

# scan MODE DIR [VIEWS]: scripts/swift-scan.awk over the Swift files below DIR, sorted. VIEWS: names that are view
# types already. Returns 1 when DIR is missing, can't be read in full, or holds no Swift file.
# (find runs on its own: in a `< <(...)` its exit status would be lost.)
scan() {
  local mode="$1" dir="$2" views="${3:-}" files=() f raw sorted links
  [ -d "$dir" ] || { echo "ui-guard: no directory $dir" >&2; return 1; }
  [ -r "$dir" ] && [ -x "$dir" ] || { echo "ui-guard: can't read $dir" >&2; return 1; }
  links="$(find "$dir" -type l)" || { echo "ui-guard: can't read all of $dir (find failed)" >&2; return 1; }
  if [ -n "$links" ]; then
    echo "ui-guard: symlinks are not allowed in $dir:" >&2
    while IFS= read -r f; do echo "  $f" >&2; done <<< "$links"
    return 1
  fi
  raw="$(find "$dir" -type f -name '*.swift')" || { echo "ui-guard: can't read all of $dir (find failed)" >&2; return 1; }
  [ -n "$raw" ] || { echo "ui-guard: no .swift file in $dir" >&2; return 1; }
  sorted="$(LC_ALL=C sort <<< "$raw")" || return 1
  while IFS= read -r f; do
    [ -r "$f" ] || { echo "ui-guard: can't read $f" >&2; return 1; }
    files+=("$f")
  done <<< "$sorted"
  awk -v mode="$mode" -v root="$root/" -v views="$views" -f "$here/swift-scan.awk" "${files[@]}" | LC_ALL=C sort -u
}

# (a subclass of one of the module's own AppKit classes is a view type as well)
unread="ui-guard: no view type found in $root/$ui_module_dir, where all of them are: the guard can't read it"
views="$(scan names "$root/$ui_module_dir" | tr '\n' ' ')" || { echo "$unread" >&2; exit 1; }
[ -n "$views" ] || { echo "$unread" >&2; exit 1; }
in_sources="$(scan scan "$root/Sources" "$views")" || exit 1
in_agent="$(scan scan "$root/Agent" "$views")" || exit 1
current="$(printf '%s\n%s\n' "$in_sources" "$in_agent" | sed '/^$/d' | LC_ALL=C sort -u)" || exit 1
[ "$list" = 1 ] && { [ -z "$current" ] || cut -d' ' -f2- <<< "$current"; exit 0; }

red=0
if [ -n "$current" ]; then
  echo "ui-guard: New UI goes in $ui_module_dir/ (module $ui_module_name), not Sources/ or Agent/. See CLAUDE.md." >&2
  while read -r kind file name; do
    case "$kind" in
      type) echo "  view type $name in $file" >&2 ;;
      file) echo "  $file imports SwiftUI (SwiftUI belongs in $ui_module_dir/)" >&2 ;;
    esac
  done <<< "$current"
  echo "  (Sources/ and Agent/ hold none, and there is no list to add to: put the view in $ui_module_dir/ and take it in with import $ui_module_name)" >&2
  red=1
fi
if [ -e "$root/scripts/ui-legacy.txt" ]; then
  echo "ui-guard: scripts/ui-legacy.txt is back: Sources/ and Agent/ hold no UI, so nothing can be listed as allowed. Delete it." >&2
  red=1
fi
[ "$red" = 0 ] || exit 1
echo "ui-guard: ok (Sources/ and Agent/ hold no UI: 0 view types, 0 SwiftUI files)"
