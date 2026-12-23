#!/usr/bin/env bash
# What a built cl_audit.app holds, checked and measured: read only, nothing is built, signed or started.
#   scripts/app-report.sh [cl_audit.app]      (default: build/cl_audit.app)
# Exit 1 when
#   - the Dock tile plug-in or the widget holds a symbol of the agent-usage library (_au_*), or starts on another macOS than it
#     should (the plug-in 13.0, the widget 14.0: a placed widget's API is macOS 14's; the app and its agent 13.0),
#   - the app's program and its agent's aren't the same one, or the app's signature doesn't hold,
#   - the agent's launcher isn't the pinned one (scripts/launcher-pin.sh).
# Prints each program's size in bytes, and, when GITHUB_STEP_SUMMARY is set (CI), a table of them there.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
app="${1:-$here/../build/cl_audit.app}"
[ -d "$app/Contents" ] || { echo "app-report: no app at $app" >&2; exit 2; }
bad=0
fail() { echo "FAIL $1" >&2; bad=1; }

main="$app/Contents/MacOS/UsageDock"
agent="$app/Contents/Library/LoginItems/cl_audit Agent.app/Contents/MacOS/UsageDock"
tile="$app/Contents/PlugIns/Dock Tile.docktileplugin/Contents/MacOS/DockTile"
widget="$app/Contents/PlugIns/cl_audit Widget.appex/Contents/MacOS/cl_audit-widget"
launcher="$app/Contents/Helpers/cl_audit-agent"
minos() { vtool -show-build "$1" 2>/dev/null | awk '$1 == "minos" { print $2; exit }'; }

rows=""
one() {   # one NAME FILE MINOS [none: no _au_ symbol allowed]
  [ -f "$2" ] || { fail "$1: not in the app"; return; }
  local size min syms au
  size="$(stat -f %z "$2")"; min="$(minos "$2")"
  [ "$min" = "$3" ] || fail "$1: starts on macOS ${min:-?}, not $3"
  if [ "${4:-}" = none ]; then
    # (a program whose symbols can't be listed at all would pass a count of zero: so there must be some)
    syms="$(nm "$2" 2>/dev/null)" && [ -n "$syms" ] || { fail "$1: its symbols can't be listed"; syms=""; }
    au="$(printf '%s\n' "$syms" | awk '{ print $NF }' | grep -c '^_au_' || true)"
    [ "$au" = 0 ] || fail "$1: holds $au symbols of the agent-usage library"
    echo "$1: $size bytes, macOS $min, $au _au_ symbols"
  else
    echo "$1: $size bytes, macOS $min"
  fi
  rows="$rows| $1 | $size | $min |"$'\n'
}
one "UsageDock (the app)" "$main" 13.0
one "UsageDock (the agent)" "$agent" 13.0
one "DockTile (the Dock tile plug-in)" "$tile" 13.0 none
one "cl_audit-widget" "$widget" 14.0 none
one "cl_audit-agent (the launcher)" "$launcher" 13.0
# (the one difference is what signing writes into each: the identifier. The program is the same build)
uuid() { dwarfdump --uuid "$1" 2>/dev/null | awk '{ print $2 }'; }
[ -n "$(uuid "$main")" ] && [ "$(uuid "$main")" = "$(uuid "$agent")" ] || fail "the agent's UsageDock is another build than the app's"
if codesign --verify --deep --strict "$app" 2>/dev/null; then echo "signature: valid, everything nested included"; else fail "the app's signature doesn't hold"; fi
"$here/launcher-pin.sh" "$launcher" || bad=1

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  { echo "| Program | Bytes | From macOS |"; echo "|---|---:|---|"; printf '%s' "$rows"; } >> "$GITHUB_STEP_SUMMARY"
fi
exit $bad
