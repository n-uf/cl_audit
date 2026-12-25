#!/usr/bin/env bash
# What a built cl_audit.app holds, checked and measured: read only, nothing is built, signed or started.
#   scripts/app-report.sh [cl_audit.app]      (default: build/cl_audit.app)
# Exit 1 when
#   - the Dock tile plug-in, the widget or the Dock icon host holds something it must not (scripts/isolation.sh says how that is read):
#     the plug-in no agent-usage, SwiftUI, Charts, Keychain, Runs, ClaudeAuth or URLSession, the widget no agent-usage, Keychain, Runs or URLSession, the host no entitlement,
#     agent-usage, Keychain, Runs, ClaudeAuth, URLSession, Charts or SwiftUI, and none of them a library that isn't the system's,
#   - a program starts on another macOS than it should (13.0; the widget 14.0: a placed widget's API is macOS 14's),
#   - the app's program and its agent's aren't the same one, or the app's signature doesn't hold,
#   - the agent's launcher isn't the pinned one (scripts/launcher-pin.sh).
# Prints each program's size in bytes, and, when GITHUB_STEP_SUMMARY is set (CI), a table of them there.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
app="${1:-$here/../build/cl_audit.app}"
[ -d "$app/Contents" ] || { echo "app-report: no app at $app" >&2; exit 2; }
. "$here/isolation.sh"
bad=0
fail() { echo "FAIL $1" >&2; bad=1; }

main="$app/Contents/MacOS/UsageDock"
agent="$app/Contents/Library/LoginItems/cl_audit Agent.app/Contents/MacOS/UsageDock"
tile="$app/Contents/PlugIns/Dock Tile.docktileplugin/Contents/MacOS/DockTile"
widget="$app/Contents/PlugIns/cl_audit Widget.appex/Contents/MacOS/cl_audit-widget"
host="$app/Contents/Helpers/AuditIconHost"
launcher="$app/Contents/Helpers/cl_audit-agent"
# (the host is stripped: its symbol file lies beside a fresh build, and nowhere for an installed app)
host_symbols="$(dirname "$app")/AuditIconHost.dSYM"; [ -d "$host_symbols" ] || host_symbols=""
minos() { vtool -show-build "$1" 2>/dev/null | awk '$1 == "minos" { print $2; exit }'; }

rows=""
one() {   # one NAME FILE MINOS
  [ -f "$2" ] || { fail "$1: not in the app"; return 1; }
  local size min
  size="$(stat -f %z "$2")"; min="$(minos "$2")"
  [ "$min" = "$3" ] || fail "$1: starts on macOS ${min:-?}, not $3"
  echo "$1: $size bytes, macOS $min"
  rows="$rows| $1 | $size | $min |"$'\n'
}
one "UsageDock (the app)" "$main" 13.0
one "UsageDock (the agent)" "$agent" 13.0
if one "DockTile (the Dock tile plug-in)" "$tile" 13.0; then
  isolated DockTile "$tile" "" usage swiftui charts keychain runs auth network foreign || bad=1
fi
if one "cl_audit-widget" "$widget" 14.0; then
  isolated cl_audit-widget "$widget" "" usage keychain runs network foreign || bad=1
fi
if one "AuditIconHost (the Dock icon apps' program)" "$host" 13.0; then
  [ -n "$host_symbols" ] || echo "AuditIconHost: no symbol file beside the app: only what it imports is read"
  isolated AuditIconHost "$host" "$host_symbols" entitlements usage keychain runs auth network charts swiftui foreign || bad=1
fi
one "cl_audit-agent (the launcher)" "$launcher" 13.0
# (the one difference is what signing writes into each: the identifier. The program is the same build)
[ -n "$(program_uuid "$main")" ] && [ "$(program_uuid "$main")" = "$(program_uuid "$agent")" ] || fail "the agent's UsageDock is another build than the app's"
if codesign --verify --deep --strict "$app" 2>/dev/null; then echo "signature: valid, everything nested included"; else fail "the app's signature doesn't hold"; fi
"$here/launcher-pin.sh" "$launcher" || bad=1

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  { echo "| Program | Bytes | From macOS |"; echo "|---|---:|---|"; printf '%s' "$rows"; } >> "$GITHUB_STEP_SUMMARY"
fi
exit $bad
