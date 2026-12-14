#!/usr/bin/env bash
# The quick look, and the release check: compiles cl_ui and Gallery/main.swift against it and draws every main control in each
# face (Std, Black, Silver) into PNGs, in seconds, without building an app. Nothing but cl_ui is compiled.
#   scripts/gallery.sh              build, draw into .work/gallery/out, say how many pictures
#   scripts/gallery.sh --no-build   draw with the last build
#   scripts/gallery.sh --clean      remove the last build first (.work/gallery)
# Green (exit 0): both compile, the lint passes, the program ends well, and every face has the same number of non-empty pictures.
# cl_ui is built as the apps' checks build it (-Onone -enable-testing), so what is drawn is what their suites reach.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
. "$here/scripts/modules.sh"

build=1; clean=0
for a in "$@"; do
  case "$a" in
    --no-build) build=0 ;;
    --clean) clean=1 ;;
    -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
    *) echo "unknown argument: $a (--no-build, --clean)" >&2; exit 64 ;;
  esac
done

work="$here/.work/gallery"
mods="$work/modules"
bin="$work/cl_ui-gallery"
out="$work/out"
home="$work/home"      # the program runs with this as its home, so it reads and writes nothing of the real one

if [ $clean = 1 ]; then echo "removing the last build ($work)…"; rm -rf "$work"; fi
mkdir -p "$work"

if [ $build = 1 ]; then
  t0="$(date +%s)"
  echo "compiling cl_ui…"
  ui_build "$mods" -Onone -enable-testing
  echo "compiling the gallery…"
  rm -f "$bin"
  link=(); while IFS= read -r f; do link+=("$f"); done < <(ui_link "$mods")
  # (at the apps' target, macOS 13, as cl_ui itself is built: a control needing macOS 14 fails here, as in the apps' gallery check)
  swiftc -Onone -swift-version 5 -target "$ui_target" -o "$bin" "$here/Gallery/main.swift" "${link[@]}"
  echo "built in $(( $(date +%s) - t0 )) s"
fi
[ -x "$bin" ] || { echo "no gallery program at $bin (run without --no-build)" >&2; exit 1; }

rm -rf "$out" "$home"; mkdir -p "$out" "$home"
HOME="$home" CFFIXED_USER_HOME="$home" "$bin" "$out" > "$work/run.log" || { echo "the gallery program failed:" >&2; tail -20 "$work/run.log" >&2; exit 1; }
# A process's name is its preference domain: cfprefsd may write cl_ui-gallery.plist into the real ~/Library/Preferences whatever
# CFFIXED_USER_HOME says, a moment after the run. That one name belongs to no other program, so it alone is removed.
sleep 1; rm -f -- "$HOME/Library/Preferences/cl_ui-gallery.plist"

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
