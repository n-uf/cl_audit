#!/usr/bin/env bash
# The checks that only read the repository: no compiler, nothing of macOS, so any machine with bash, git, awk and python3 runs
# them (nuf.yaml's Linux runner, CI, a Mac).
#   scripts/static-gates.sh [ui|leaks|launcher|ci]...     (none named: all)
#
#   ui        scripts/ui-guard.sh: no new view type or SwiftUI file in Sources/, and scripts/ui-legacy.txt holds no line main's lacks.
#             A clone without main fetches its newest commit from GitHub first: whether the baseline grew is judged, never skipped
#   leaks     Checks/tools/leakscan.py over Checks/, the contract and its docs: real addresses, ids and personal paths. The key shapes
#             are the app's own Swift code's (Sources/SecretScan.swift): Checks/run.sh scan looks for them, on a Mac. The personal
#             and business words are in nobody's reach but their owner's: that part says it is skipped where there is no list
#   launcher  the agent's launcher is the pinned source (Launcher/PIN)
#   ci        every suite of `Checks/run.sh all` is in the CI workflow, but the one that needs a person's screen (surfaces)
# Exit 1 when any of them is red.
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$root" || exit 1
main_url=https://github.com/n-uf/cl_audit.git

gate_ui() {
  local r ref=""
  for r in origin/main main; do git merge-base HEAD "$r" >/dev/null 2>&1 && { ref="$r"; break; }; done
  if [ -z "$ref" ]; then
    git fetch -q --no-tags --depth 1 "$main_url" +refs/heads/main:refs/remotes/origin/main \
      || { echo "main couldn't be fetched, so whether the baseline grew can't be judged" >&2; return 1; }
    ref=origin/main
  fi
  UI_GUARD_MAIN="$ref" scripts/ui-guard.sh
}

gate_leaks() {
  python3 -I -B Checks/tools/leakscan.py --self-test && python3 -I -B Checks/tools/leakscan.py Checks Contract docs/contract --no-keys
}

gate_launcher() { scripts/launcher-pin.sh --source; }

gate_ci() {
  python3 -I -B - <<'EOF'
import re, sys
run = open('Checks/run.sh', encoding='utf-8').read()
flow = open('.github/workflows/ci.yml', encoding='utf-8').read()
every = set(re.search(r'^\s*all\) suites\+=\(([^)]*)\)', run, re.M).group(1).split())
ran = [s for line in re.findall(r'^\s*(?:- )?suites: (.*)$', flow, re.M) for s in line.split()]
bad = [f'{s} is in no shard' for s in sorted(every - {'surfaces'} - set(ran))]
bad += [f'{s} is no suite of Checks/run.sh all' for s in sorted(set(ran) - every)]
bad += [f'{s} is in two shards' for s in sorted({s for s in ran if ran.count(s) > 1})]
for b in bad: print('ci.yml: ' + b)
if not bad: print(f'ci.yml: all {len(ran)} suites that need no screen run, each once')
sys.exit(1 if bad else 0)
EOF
}

[ $# -gt 0 ] || set -- ui leaks launcher ci
red=0
for g in "$@"; do
  case "$g" in ui|leaks|launcher|ci) ;; *) echo "unknown gate: $g (ui, leaks, launcher, ci)" >&2; exit 64 ;; esac
  echo "=== $g"
  "gate_$g"; st=$?
  echo "=== $g exit $st"
  [ "$st" = 0 ] || red=1
done
exit $red
