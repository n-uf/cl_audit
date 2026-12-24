#!/usr/bin/env bash
# The static rules, without a Mac: what each source may import and must not contain, and no SwiftUI in CLUITokens (ui_lint in
# scripts/modules.sh, which every build runs too). Then the lint is proved: each planted fault must be refused. nuf.yaml runs this.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
. "$here/scripts/modules.sh"

ui_lint
echo "ok: the lint passes on $(ui_sources | wc -l | tr -d ' ') sources"

plant="$(mktemp -d)"; trap 'rm -rf "$plant"' EXIT
mkdir -p "$plant/Sources/CLUITokens" "$plant/Sources/CLUI/Primitives"
bad=0
# refused WHERE LINE: a tree holding just that line in that file must fail; allowed WHERE LINE: it must pass
try() {
  local want="$1" where="$2" line="$3" got=refused
  find "$plant/Sources" -name '*.swift' -delete
  printf '%s\n' "$line" > "$plant/Sources/$where"
  if (ui_root="$plant"; ui_lint) >/dev/null 2>&1; then got=allowed; fi
  [ "$got" = "$want" ] || { echo "the lint $got what it should have $want: $line (in $where)" >&2; bad=1; }
}
for line in 'import SwiftUI' '@_exported import SwiftUI' 'internal import SwiftUICore' 'import class SwiftUI.NSHostingView' 'let x: SwiftUI.Color' 'import Security'; do try refused CLUITokens/a.swift "$line"; done
for line in 'import ProfileCore' 'import Combine' '@testable import AddressPrivacy' 'let d = UserDefaults.standard' '@AppStorage("x") var x = 1' 'FileManager.default' 'let p = Process()' \
  'NSWorkspace.shared' 'NotificationCenter.default' 'NSApp.windows' 'NSLog("x")' '#if CL_AUDIT_CHECKS' 'let name = "cl_quick"' 'if #available(macOS 14, *) {}'; do try refused CLUI/a.swift "$line"; done
for line in 'import AppKit' 'import CoreGraphics' '// import SwiftUI'; do try allowed CLUITokens/a.swift "$line"; done
for line in 'import SwiftUI' '@_exported import CLUITokens' '// nothing of cl_audit here'; do try allowed CLUI/a.swift "$line"; done
try allowed CLUI/Primitives/CLWindowChrome.swift 'if #available(macOS 26, *) {}'
[ "$bad" = 0 ] || exit 1
echo "ok: every planted fault is refused"
