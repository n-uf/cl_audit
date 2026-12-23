#!/usr/bin/env bash
# The agent's launcher (Launcher/main.c, cl_audit.app/Contents/Helpers/cl_audit-agent) is the pinned one (Launcher/PIN): an ad hoc
# signed program is known to macOS by its exact hash, so a launcher with other bytes loses the person's "Allow in the Background".
#   scripts/launcher-pin.sh --source      the source is the pinned one (any system: no compiler, nothing of macOS)
#   scripts/launcher-pin.sh FILE          that, and the built launcher FILE: prints its SHA-256; when the SDK and linker that made it
#                                         are the pinned ones it must be the pinned file, byte for byte. Made with others it can't
#                                         be: said, not failed (CI's Xcode is another). One signed with a Developer ID is known by
#                                         its team instead: only printed.
# Exit 1 when something pinned differs.
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
pin="$root/Launcher/PIN"
want_source="$(awk '$1 == "source" { print $2 }' "$pin" 2>/dev/null)"
want_signed="$(awk '$1 == "signed" { print $2 }' "$pin" 2>/dev/null)"
want_by="$(awk '$1 == "signed" { print $3, $4, $5, $6 }' "$pin" 2>/dev/null)"
[ -n "$want_source" ] && [ -n "$want_signed" ] && [ -n "$want_by" ] || { echo "FAIL launcher: Launcher/PIN names no source or no signed file" >&2; exit 1; }

got="$(sha "$root/Launcher/main.c")"
if [ "$got" != "$want_source" ]; then
  echo "FAIL launcher: Launcher/main.c is $got, pinned $want_source. A changed launcher asks everybody to allow cl_audit's background item again: change it only for a defect worth that, and the pin with it" >&2
  exit 1
fi
echo "launcher: source sha256 $got, as pinned"
[ "${1:-}" != --source ] || exit 0

file="${1:?usage: launcher-pin.sh --source | FILE}"
[ -f "$file" ] || { echo "FAIL launcher: no file at $file" >&2; exit 1; }
got="$(sha "$file")"
by="$(vtool -show-build "$file" 2>/dev/null | awk '$1 == "sdk" { sdk = $2 } $1 == "version" { ld = $2 } END { print "sdk", sdk, "ld", ld }')"
echo "launcher: signed sha256 $got ($by)"
signed="$(codesign -dv "$file" 2>&1)"      # (kept, not piped: grep -q ends early, and pipefail would take that for a failure)
if ! grep -q '^Signature=adhoc$' <<< "$signed"; then
  echo "launcher: not signed ad hoc, so macOS doesn't know it by its bytes: not compared"
elif [ "$by" != "$want_by" ]; then
  echo "launcher: NOTE: pinned with $want_by, so its bytes can't be compared; an app shipped with this one asks for the background item again"
elif [ "$got" != "$want_signed" ]; then
  echo "FAIL launcher: the same SDK and linker made another file than the pinned $want_signed" >&2
  exit 1
else
  echo "launcher: byte for byte the pinned one"
fi
