#!/usr/bin/env bash
# The checks that only read the repository: no compiler, nothing of macOS, so any machine with bash, git, awk and python3 runs
# them (nuf.yaml's Linux runner, CI, a Mac). None of them uses the network.
#   scripts/static-gates.sh [ui|leaks|launcher|package|net|ci|dag]...     (none named: all)
#
#   ui        scripts/ui-guard.sh: no view type and no SwiftUI file in Sources/ or Agent/, and no list of allowed ones. It judges the tree
#             alone, never main's, so a clone of one commit is enough
#   leaks     Checks/tools/leakscan.py over Checks/, the contract and its docs: real addresses, ids and personal paths. The key shapes
#             are the app's own Swift code's (Sources/SecretScan.swift): Checks/run.sh scan looks for them, on a Mac. The personal
#             and business words are in nobody's reach but their owner's: that part says it is skipped where there is no list
#   launcher  the agent's launcher is the pinned source (Launcher/PIN)
#   package   scripts/package.sh --check: Package.swift names the files the recipes compile (building it needs a Mac)
#   net       no code of the app's names URLSession.shared or URLSessionConfiguration.default, whose cache on the disk may keep
#             a request with its token: such a request goes through Sources/DirectTransport.swift
#   ci        every suite of `Checks/run.sh all` is in the CI workflow, but the one that needs a person's screen (surfaces),
#             and its static job runs this script
#   dag       scripts/dag-ratchet.py --self-test and --check: Sources/ file/type SCC sizes and nonisolated(unsafe) count stay within ceilings
# Exit 1 when any of them is red.
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$root" || exit 1

gate_ui() { scripts/ui-guard.sh; }

gate_leaks() {
  python3 -I -B Checks/tools/leakscan.py --self-test && python3 -I -B Checks/tools/leakscan.py Checks Contract docs/contract --no-keys
}

gate_launcher() { scripts/launcher-pin.sh --source; }

gate_package() { scripts/package.sh --check; }

gate_net() {
  local folders=(Sources Modules DockTile IconHost Widget Agent) f hits st
  # (a folder that is gone is no pass, and macOS's grep doesn't always say so in its exit code)
  for f in "${folders[@]}"; do [ -d "$f" ] || { echo "net: no folder $f"; return 1; }; done
  hits="$(grep -rnE --include='*.swift' 'URLSession\.shared|URLSessionConfiguration\.default' "${folders[@]}")"; st=$?
  [ "$st" -le 1 ] || { echo "net: the sources can't be searched (grep exit $st)"; return 1; }
  hits="$(printf '%s\n' "$hits" | grep -vE '^[^:]*:[0-9]+:[[:space:]]*//' | grep .)"
  if [ -n "$hits" ]; then
    printf '%s\n' "$hits"
    echo "net: URLSession.shared and URLSessionConfiguration.default can keep a request, its token too, in a cache on the disk: use DirectTransport.send"
    return 1
  fi
  echo "net: no URLSession.shared or URLSessionConfiguration.default in ${folders[*]}"
}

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
if not (static and re.search(r'^\s+(?:- )?run: scripts/static-gates\.sh$', static.group(1), re.M)):
    bad.append("the static job doesn't run the whole of scripts/static-gates.sh: nobody keeps UI out of Sources/ or Agent/ there")
for b in bad: print('ci.yml: ' + b)
if not bad: print(f'ci.yml: all {len(ran)} suites that need no screen run, each once; the static job runs every gate')
sys.exit(1 if bad else 0)
EOF
}

gate_dag() { python3 -I -B scripts/dag-ratchet.py --self-test && python3 -I -B scripts/dag-ratchet.py --check; }

[ $# -gt 0 ] || set -- ui leaks launcher package net ci dag
red=0
for g in "$@"; do
  case "$g" in ui|leaks|launcher|package|net|ci|dag) ;; *) echo "unknown gate: $g (ui, leaks, launcher, package, net, ci, dag)" >&2; exit 64 ;; esac
  echo "=== $g"
  "gate_$g"; st=$?
  echo "=== $g exit $st"
  [ "$st" = 0 ] || red=1
done
exit $red
