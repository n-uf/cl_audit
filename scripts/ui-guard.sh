#!/usr/bin/env bash
# The UI guard: new UI goes in the UI module (Modules/audit_ui/), not in Sources/. Run by build.sh before it compiles;
# Checks/uiguard.sh proves it. It lists every view type in Sources/*.swift (a SwiftUI View, ViewModifier, Shape, Layout,
# GeometryEffect, Transition, Scene, Commands, ToolbarContent, PreviewProvider, one of SwiftUI's style protocols
# (ButtonStyle, ToggleStyle ...) or NSViewRepresentable; an AppKit NSView, NSPanel, NSWindow, NSMenu, NSButton, NSTextView,
# NSSlider ... subclass, a CALayer; a subclass of any of those that is itself in the baseline or found here, a local
# `protocol P: View` and its conformers; declared or in an extension; scripts/swift-scan.awk does the reading) and every file
# that imports SwiftUI, and compares them with the committed baseline, scripts/ui-legacy.txt, which holds today's. Anything
# not in the baseline fails the build, and so does a baseline entry that is no longer in Sources/ (a stale entry is a free
# slot: the same name added again would pass). A type moved out of Sources/ is dropped with --update-baseline; the baseline
# only ever shrinks: in a git checkout whose main has a baseline, a line the copy at the merge-base with main lacks fails the
# build too (so a moved or split type, which would be a new line, fails: move it into the UI module instead).
#   scripts/ui-guard.sh                    check the tree; exit 1 on a view type or SwiftUI file not in the baseline, a
#                                          baseline entry no longer in Sources/, or a baseline line main's copy lacks
#   scripts/ui-guard.sh --update-baseline  drop baseline entries that are gone from Sources/; never adds one (a new view
#                                          type still fails, so the baseline cannot be a way in)
#   scripts/ui-guard.sh --root DIR         a tree other than this repo (the check's planted copy)
#   scripts/ui-guard.sh --list             print what the tree holds now, one entry per line without the baseline's `type`/`file`
#                                          prefixes, so it can't be pasted in as a baseline (for a review)
# Baseline lines: `type Sources/File.swift TypeName` and `file Sources/File.swift` (a file that imports SwiftUI).
# Not scanned: Widget/WidgetViews.swift and DockTile/Plugin.swift (see CLAUDE.md).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd -P)"
update=0 list=0
while [ $# -gt 0 ]; do
  case "$1" in
    --update-baseline) update=1 ;;
    --list) list=1 ;;
    --root) root="$(cd "$2" && pwd -P)"; shift ;;
    *) echo "usage: ui-guard.sh [--update-baseline] [--list] [--root DIR]" >&2; exit 64 ;;
  esac
  shift
done
. "$here/ui-module.sh"
baseline="$root/scripts/ui-legacy.txt"
export LC_ALL=C

# every view type and SwiftUI-importing file of Sources/*.swift, as baseline lines, sorted
found() {
  local files=("$root"/Sources/*.swift)
  [ -e "${files[0]}" ] || return 0
  awk -v mode=scan -v baseline="$baseline" -f "$here/swift-scan.awk" "${files[@]}" | sort -u
}

current="$(found)"
[ "$list" = 1 ] && { printf '%s\n' "$current" | cut -d' ' -f2-; exit 0; }
body() { grep -v '^[[:space:]]*#' | grep -v '^[[:space:]]*$' | sort -u || true; }
legacy="$(body < "$baseline" 2>/dev/null)"

# The baseline only shrinks: every line must be in the copy at the merge-base with main. Skipped when DIR isn't a git
# checkout of its own (the check's planted copy), there is no main, or main has no baseline yet.
grown=""
if [ "$(git -C "$root" rev-parse --show-toplevel 2>/dev/null)" = "$root" ] \
   && mb="$(git -C "$root" merge-base HEAD main 2>/dev/null)" \
   && mainbase="$(git -C "$root" show "$mb:scripts/ui-legacy.txt" 2>/dev/null)"; then
  grown="$(comm -23 <(printf '%s\n' "$legacy") <(printf '%s\n' "$mainbase" | body) | grep -v '^$' || true)"
fi

new="$(comm -13 <(printf '%s\n' "$legacy") <(printf '%s\n' "$current") | grep -v '^$' || true)"
gone="$(comm -23 <(printf '%s\n' "$legacy") <(printf '%s\n' "$current") | grep -v '^$' || true)"

if [ "$update" = 1 ]; then
  if [ -n "$gone" ]; then
    { grep '^[[:space:]]*#' "$baseline"; comm -12 <(printf '%s\n' "$legacy") <(printf '%s\n' "$current") | grep -v '^$'; } > "$baseline.tmp" || true
    mv "$baseline.tmp" "$baseline"
    echo "ui-guard: dropped $(printf '%s\n' "$gone" | wc -l | tr -d ' ') entries that are gone from Sources/:"
    printf '%s\n' "$gone" | sed 's/^/  /'
  else
    echo "ui-guard: nothing to drop; the baseline is as small as Sources/ allows"
  fi
fi

if [ -n "$grown" ]; then
  echo "ui-guard: scripts/ui-legacy.txt has $(printf '%s\n' "$grown" | wc -l | tr -d ' ') lines that main's copy (at the merge-base) lacks: the baseline only shrinks." >&2
  printf '%s\n' "$grown" | sed 's/^/  /' >&2
  echo "  (a type moved or split in Sources/ is a new line: move it into $ui_module_dir/ instead)" >&2
  exit 1
fi
if [ -n "$new" ]; then
  echo "ui-guard: New UI goes in $ui_module_dir/ (module $ui_module_name), not Sources/. See CLAUDE.md." >&2
  while IFS= read -r l; do
    case "$l" in
      "type "*) set -- $l; echo "  view type $3 in $2 is not in scripts/ui-legacy.txt" >&2 ;;
      "file "*) set -- $l; echo "  $2 imports SwiftUI and is not in scripts/ui-legacy.txt (SwiftUI belongs in $ui_module_dir/)" >&2 ;;
    esac
  done <<< "$new"
  echo "  (the baseline only shrinks: do not add to it; put the view in $ui_module_dir/ and take it in with import $ui_module_name)" >&2
  exit 1
fi
if [ -n "$gone" ] && [ "$update" = 0 ]; then
  # a stale entry is a free slot: the same name added again would pass, so the baseline always equals the tree
  echo "ui-guard: scripts/ui-legacy.txt lists $(printf '%s\n' "$gone" | wc -l | tr -d ' ') entries that are no longer in Sources/: run scripts/ui-guard.sh --update-baseline (it only removes)." >&2
  printf '%s\n' "$gone" | sed 's/^/  /' >&2
  exit 1
fi
[ "$update" = 1 ] || echo "ui-guard: ok ($(printf '%s\n' "$current" | grep -c '^type ') legacy view types, $(printf '%s\n' "$current" | grep -c '^file ') SwiftUI files, none new)"
