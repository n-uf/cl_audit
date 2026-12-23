#!/usr/bin/env bash
# The checks that only read the repository: no compiler, nothing of macOS, so any machine with bash, git, awk and python3 runs
# them (nuf.yaml's Linux runner, CI, a Mac). None of them uses the network.
#   scripts/static-gates.sh [ui|leaks|launcher|ci]...     (none named: all)
#
#   ui        scripts/ui-guard.sh: no new view type or SwiftUI file in Sources/, no stale line in scripts/ui-legacy.txt, and none that
#             main's copy at the merge-base lacks. A clone of one commit has no merge-base: that last part is then left to CI's static
#             job, whose checkout holds the whole history, and the log says so
#   leaks     Checks/tools/leakscan.py over Checks/, the contract and its docs: real addresses, ids and personal paths. The key shapes
#             are the app's own Swift code's (Sources/SecretScan.swift): Checks/run.sh scan looks for them, on a Mac. The personal
#             and business words are in nobody's reach but their owner's: that part says it is skipped where there is no list
#   launcher  the agent's launcher is the pinned source (Launcher/PIN)
#   ci        every suite of `Checks/run.sh all` is in the CI workflow, but the one that needs a person's screen (surfaces),
#             and its static job checks out the whole history (`ui` above needs it there)
# Exit 1 when any of them is red.
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$root" || exit 1

gate_ui() {
  local r
  for r in origin/main main; do
    git merge-base HEAD "$r" >/dev/null 2>&1 || continue
    UI_GUARD_MAIN="$r" scripts/ui-guard.sh
    return
  done
  echo "ui: NOTE: no merge-base with main in this clone. Sources/ and scripts/ui-legacy.txt are checked against each other; that the"
  echo "ui: NOTE: baseline only shrinks is not judged here: .github/workflows/ci.yml's static job does that (fetch-depth: 0)"
  scripts/ui-guard.sh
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
static = re.search(r'^  static:\n((?:    .*\n|\s*\n)*)', flow, re.M)
if not (static and re.search(r'^\s+fetch-depth: 0\b', static.group(1), re.M) and 'scripts/static-gates.sh' in static.group(1)):
    bad.append("the static job doesn't run scripts/static-gates.sh on the whole history (fetch-depth: 0): nobody judges the UI baseline")
for b in bad: print('ci.yml: ' + b)
if not bad: print(f'ci.yml: all {len(ran)} suites that need no screen run, each once; static has the whole history')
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
