#!/usr/bin/env bash
# The quick look, and the release check: compiles cl_ui and draws and judges every control, without building an app. Nothing but
# cl_ui is compiled. Two programs:
#   Gallery/main.swift          each main control in each face, into .work/gallery/out, and the cut-label detector proved. One file
#                               over cl_ui alone: the apps' own gallery checks compile it too
#   Gallery/Bench, Gallery/Audit   every control in every face, contrast, state and width, into .work/gallery/bench, and the audits:
#                               no cut label, nothing moves more than half a point, every control has a name, contrast
#
#   scripts/gallery.sh              build, draw, judge, say how many pictures
#   scripts/gallery.sh --quick      the bench with a few looks only
#   scripts/gallery.sh --no-build   with the last build
#   scripts/gallery.sh --clean      remove the last build first (.work/gallery)
# Green (exit 0): both compile, the lint passes, both programs end well, and every face has the same number of non-empty pictures.
# cl_ui is built as the apps' checks build it (-Onone -enable-testing), so what is drawn is what their suites reach.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
. "$here/scripts/modules.sh"

build=1; clean=0; bench_args=()
for a in "$@"; do
  case "$a" in
    --no-build) build=0 ;;
    --clean) clean=1 ;;
    --quick) bench_args+=(--quick) ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    *) echo "unknown argument: $a (--quick, --no-build, --clean)" >&2; exit 64 ;;
  esac
done

work="$here/.work/gallery"
mods="$work/modules"
out="$work/out"
home="$work/home"      # the programs run with this as their home, so they read and write nothing of the real one

if [ $clean = 1 ]; then echo "removing the last build ($work)…"; rm -rf "$work"; fi
mkdir -p "$work"

if [ $build = 1 ]; then
  t0="$(date +%s)"
  echo "compiling cl_ui…"
  ui_build "$mods" -Onone -enable-testing
  echo "compiling the gallery and the bench…"
  rm -f "$work/cl_ui-gallery" "$work/cl_ui-bench"
  link=(); while IFS= read -r f; do link+=("$f"); done < <(ui_link "$mods")
  # (at the apps' target, macOS 13, as cl_ui itself is built: a control needing macOS 14 fails here, as in the apps' gallery check.
  # The gallery in Swift 5, as an app of today imports cl_ui; the bench in Swift 6)
  swiftc -Onone -swift-version 5 -target "$ui_target" -o "$work/cl_ui-gallery" "$here/Gallery/main.swift" "${link[@]}"
  swiftc -Onone -swift-version 6 -target "$ui_target" -o "$work/cl_ui-bench" "$here"/Gallery/Audit/*.swift "$here/Gallery/Bench/main.swift" "${link[@]}"
  echo "built in $(( $(date +%s) - t0 )) s"
fi

# run_program NAME FOLDER [args...]: draws into FOLDER, its words into .work/gallery/NAME.log
run_program() {
  local name="$1" into="$2" bin="$work/cl_ui-$1" ok=0; shift 2
  [ -x "$bin" ] || { echo "no program at $bin (run without --no-build)" >&2; return 1; }
  rm -rf "$into" "$home"; mkdir -p "$into" "$home"
  HOME="$home" CFFIXED_USER_HOME="$home" "$bin" "$into" "$@" > "$work/$name.log" 2>&1 || ok=$?
  # A process's name is its preference domain: cfprefsd may write <name>.plist into the real ~/Library/Preferences whatever
  # CFFIXED_USER_HOME says, a moment after the run. These names belong to no other program, so they alone are removed.
  sleep 1; rm -f -- "$HOME/Library/Preferences/cl_ui-$name.plist"
  [ "$ok" = 0 ] || { echo "the $name program failed ($ok):" >&2; { grep -A 12 '^FAIL' "$work/$name.log" || tail -20 "$work/$name.log"; } | head -80 >&2; return 1; }
}

run_program gallery "$out"

# one set of pictures per face, the same number in each, none empty
n=-1; bad=0
for face in std black silver; do
  c=0
  for f in "$out"/*-"$face".png; do
    [ -e "$f" ] || continue
    [ -s "$f" ] || { echo "empty picture: $f" >&2; bad=1; }
    c=$((c + 1))
  done
  [ "$c" -gt 0 ] || { echo "no pictures in the $face face" >&2; bad=1; }
  [ "$n" -lt 0 ] || [ "$n" -eq "$c" ] || { echo "the $face face has $c pictures, the one before it $n" >&2; bad=1; }
  n="$c"
done
[ "$bad" = 0 ] || exit 1
echo "gallery: $((n * 3)) pictures ($n controls in 3 faces) in $out"

run_program bench "$work/bench" ${bench_args[@]+"${bench_args[@]}"}
grep '^ok' "$work/bench.log" | sed 's/^/bench: /'
echo "bench: $(find "$work/bench" -name '*.png' | wc -l | tr -d ' ') pictures in $work/bench"
