#!/usr/bin/env bash
# The static rules, without a Mac: what each source may import and must not contain, and no SwiftUI in CLUITokens (ui_lint in
# scripts/modules.sh, which every build runs too); and in any file of the repository, no string shaped like a key and no
# person's home path. Then both are proved: each planted fault must be refused. nuf.yaml runs this.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
. "$here/scripts/modules.sh"

ui_lint
echo "ok: the lint passes on $(ui_sources | wc -l | tr -d ' ') sources"

# the shapes of keys and tokens, and of a home folder's path: NAME::EXTENDED_REGEXP
leak_kinds=(
  'a private key::-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY-----'
  'an Anthropic key::sk-ant-[a-z0-9]+-[A-Za-z0-9_-]{20,}'
  'an OpenAI key::sk-(proj|svcacct|admin)-[A-Za-z0-9_-]{20,}'
  'a GitHub token::(gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{40,})'
  'an npm token::npm_[A-Za-z0-9]{36}'
  'an AWS key::(AKIA|ASIA)[0-9A-Z]{16}'
  'a Google key::AIza[0-9A-Za-z_-]{35}'
  'a Slack token::xox[abeoprs]-[A-Za-z0-9-]{20,}'
  'a Stripe key::[rs]k_live_[0-9A-Za-z]{20,}'
  'a personal path::/Users/[A-Za-z0-9._-]+/'
)

# the files of the tree at .: git's (tracked, and new ones it doesn't ignore), or every file where there is no git
leak_files() {
  if [ -e .git ]; then git ls-files -z --cached --others --exclude-standard
  else find . -type f -not -path './.build/*' -not -path './.work/*' -print0
  fi
}

# leaks ROOT: prints FILE:LINE and the kind of each hit, never what was found, and fails if there is one. /Users/Shared/ is nobody's.
leaks() {
  local kind hits bad=0
  # (a list that came out empty would pass everything)
  [ "$(cd "$1" && leak_files | tr -cd '\0' | wc -c)" -gt 0 ] || { echo "leaks: no file to scan in $1" >&2; return 1; }
  for kind in "${leak_kinds[@]}"; do
    hits="$(cd "$1" && leak_files | xargs -0 grep -HInoE -e "${kind#*::}" -- 2>/dev/null | grep -v ':/Users/Shared/$' | cut -d: -f1,2 | sort -u)" || true
    [ -z "$hits" ] || { printf '%s\n' "$hits" | sed "s|\$|: ${kind%%::*}|" >&2; bad=1; }
  done
  [ "$bad" = 0 ]
}

leaks "$here" || { echo "lint: a key-shaped string or a personal path is in the files above" >&2; exit 1; }
echo "ok: no key-shaped string and no personal path"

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
  'NSWorkspace.shared' 'NotificationCenter.default' 'NSApp.windows' 'NSLog("x")' '#if CL_AUDIT_CHECKS' 'let name = "cl_quick"' 'if #available(macOS 14, *) {}' \
  'import CoreText' 'x.environment(\._accessibilityReduceMotion, true)'; do try refused CLUI/a.swift "$line"; done
for line in 'import AppKit' 'import CoreGraphics' 'import CoreText' '// import SwiftUI'; do try allowed CLUITokens/a.swift "$line"; done
for line in 'import SwiftUI' '@_exported import CLUITokens' '// nothing of cl_audit here' '@Environment(\.accessibilityReduceMotion) var still'; do try allowed CLUI/a.swift "$line"; done
try allowed CLUI/Primitives/CLWindowChrome.swift 'if #available(macOS 26, *) {}'

# the same for the leaks; (the samples are put together here, so this file holds none of them)
leak() {
  local want="$1" line="$2" got=refused
  find "$plant/Sources" -name '*.swift' -delete
  printf '%s\n' "$line" > "$plant/Sources/CLUI/a.swift"
  if leaks "$plant" >/dev/null 2>&1; then got=allowed; fi
  [ "$got" = "$want" ] || { echo "the leak check $got what it should have $want: sample $3" >&2; bad=1; }
}
x40="$(printf 'x7%.0s' {1..20})"
n=0
for line in "-----BEGIN ""RSA PRIVATE KEY-----" "sk-""ant-api03-$x40" "sk-""proj-$x40" "gh""p_$x40" "github""_pat_$x40" "npm""_${x40:0:36}" \
  "AK""IA0123456789ABCDEF" "AI""za${x40:0:35}" "xo""xb-$x40" "sk""_live_$x40" "// see /Us""ers/someone/notes"; do
  n=$((n + 1)); leak refused "$line" "$n"
done
for line in '/Users/<name>/' "/Us""ers/Shared/x" 'a sk-ant- prefix' 'ghp_short'; do n=$((n + 1)); leak allowed "$line" "$n"; done
# a file whose name starts with a dash is read, not taken for an option (git gives names as they are, with no ./ before them)
mkdir "$plant/dash" "$plant/empty"
printf '%s\n' "npm""_${x40:0:36}" > "$plant/dash/-q"
if (leak_files() { printf -- '-q\0'; }; leaks "$plant/dash") >/dev/null 2>&1; then echo "the leak check allowed a key in a file called -q" >&2; bad=1; fi
# nothing to scan is a failure, never a pass
if leaks "$plant/empty" >/dev/null 2>&1; then echo "the leak check allowed a folder with no file in it" >&2; bad=1; fi

[ "$bad" = 0 ] || exit 1
echo "ok: every planted fault is refused"
