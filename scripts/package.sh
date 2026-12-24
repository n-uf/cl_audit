#!/usr/bin/env bash
# The root Package.swift: the parts of cl_audit that stand on their own, for an editor and for a quick typecheck. build.sh builds the app.
#   scripts/package.sh            the lists hold (--check), then `swift build` of every target: audit_ui, DockTile and AuditIconHost for
#                                 macOS 13, then the widget for macOS 14 (CL_AUDIT_WIDGET=1). Into .build/ (git-ignored)
#   scripts/package.sh --check    only the lists: no compiler, any machine with bash. What Package.swift and the links in SwiftPM/ name is what
#                                 the recipes compile (scripts/dock-programs.sh, and build.sh for the widget), the pins' tags are there, and no
#                                 target has a flag that would keep the package from being built on. scripts/static-gates.sh package runs it
# CL_KIT_LOCAL and CL_UI_LOCAL are followed, as everywhere (scripts/modules.sh).
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$repo"

check() {
  local bad=0 f want have widget=()
  fail() { echo "FAIL $1" >&2; bad=1; }
  . scripts/dock-programs.sh        # tile_sources, host_sources
  # links_are FOLDER FILE...: FOLDER holds a link to each FILE of the repository and nothing else
  links_are() {
    local dir="$1"; shift
    want="$(for f in "$@"; do printf '%s -> ../../%s\n' "${f##*/}" "$f"; done | LC_ALL=C sort)"
    have="$(for f in "$dir"/*; do printf '%s -> %s\n' "${f##*/}" "$(readlink "$f" || echo "no link")"; done | LC_ALL=C sort)"
    [ "$want" = "$have" ] || fail "$dir/ isn't the links it should be (want <, have >):"$'\n'"$(diff <(echo "$want") <(echo "$have") || true)"
    for f in "$dir"/*; do [ -f "$f" ] || fail "$f leads nowhere"; done
  }
  # swift_list NAME: the strings of `let NAME = [ … ]` in Package.swift, one per line
  swift_list() { awk -v at="let $1 = [" 'index($0, at) == 1 { on = 1 } on { print } on && /\]/ { exit }' Package.swift | grep -oE '"[^"]+"' | tr -d '"'; }
  links_are SwiftPM/DockTile "${tile_sources[@]}"
  [ "$(swift_list tile)" = "$(printf '%s\n' "${tile_sources[@]}")" ] || fail "Package.swift's tile isn't tile_sources (scripts/dock-programs.sh)"
  [ "$(swift_list host)" = "$(printf '%s\n' "${host_sources[@]}")" ] || fail "Package.swift's host isn't host_sources (scripts/dock-programs.sh)"
  # the widget: the files on its compile line in build.sh, between its command and its link flags: the app's ("$here/Sources/X.swift"), which
  # SwiftPM has as links, and its own ("$here/Widget/X.swift"), which Package.swift names
  on_widget_line() { sed -n '/^swiftc .*-parse-as-library/,/widget_link/p' build.sh | grep -oE "$1/[A-Za-z0-9_]+\.swift"; }
  while IFS= read -r f; do widget+=("$f"); done < <(on_widget_line Sources)
  [ "${#widget[@]}" -gt 0 ] || fail "build.sh's compile of the widget can't be read"
  links_are SwiftPM/cl_audit_widget ${widget[@]+"${widget[@]}"}
  want="$(on_widget_line Widget | LC_ALL=C sort)"; have="$(swift_list widgetFiles | grep -E '^Widget/' | LC_ALL=C sort)"
  [ -n "$want" ] && [ "$want" = "$have" ] || fail "Package.swift's widgetFiles aren't the files of Widget/ build.sh compiles (want <, have >):"$'\n'"$(diff <(echo "$want") <(echo "$have") || true)"
  read -r have _ < Vendor/CL_KIT; [ -f "Vendor/cl_kit-$have/Package.swift" ] || fail "Vendor/cl_kit-$have has no Package.swift"
  read -r have _ < Vendor/CL_UI; [ -f "Vendor/cl_ui-$have/Package.swift" ] || fail "Vendor/cl_ui-$have has no Package.swift"
  # (the word in a comment is fine)
  if sed 's|//.*$||' Package.swift | grep -n 'unsafeFlags' >&2; then fail "Package.swift has unsafeFlags"; fi
  if sed 's|//.*$||' Package.swift | grep -nE 'url:' >&2; then fail "Package.swift depends on something that isn't in Vendor/"; fi
  [ "$bad" = 0 ] || return 1
  echo "package: ok (Package.swift and SwiftPM/ name what the recipes compile: ${#tile_sources[@]} files of the tile's, ${#host_sources[@]} of the host's, ${#widget[@]} for the widget)"
}

case "${1:-}" in
  --check) check; exit 0 ;;
  "") ;;
  *) sed -n '2,/^set -/p' "$0" | sed '$d' >&2; exit 64 ;;
esac
check
swift build
CL_AUDIT_WIDGET=1 swift build --target cl_audit_widget
echo "package: every target builds"
