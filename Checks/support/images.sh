# Sourced by Checks/run.sh and Checks/backup/vol.sh: hdiutil for a check's own images (the suites' programs have support/Images.swift).
#
#   image_try ARGS...        hdiutil ARGS, tried again while it is busy (seven tries at most, half a second to eight seconds apart); any
#                            other failure is one at once. What it said is printed when it fails for good
#   image_detach WHAT        lets go of an image, by its mount point or its device: asked, then by force
#   images_let_go DIR...     lets go of every image whose file, or whose mount point, is in one of the folders: what a program that was
#                            stopped half-way left. Never another image of this Mac's. Names each one; fails when one stays

image_waits=(0.5 1 2 4 8 8)

image_try() {
  local said st wait
  for wait in "${image_waits[@]}" last; do
    said="$(/usr/bin/hdiutil "$@" 2>&1 >/dev/null)" && return 0
    st=$?
    [ "$wait" != last ] || break
    # (no word at all is a busy moment too)
    [ -z "$said" ] || grep -qiE 'resource busy|temporarily unavailable|device not configured|no mountable file systems' <<< "$said" || break
    sleep "$wait"
  done
  printf '%s\n' "${said:-hdiutil $1 failed, status $st, and gave no reason}" >&2
  return "$st"
}

image_detach() { image_try detach "$1" 2>/dev/null || image_try detach "$1" -force; }

images_let_go() {
  local dir real dirs="" dev at bad=0
  for dir in "$@"; do
    real="$(cd "$dir" 2>/dev/null && pwd -P)" || continue
    dirs="$dirs$real"$'\n'
  done
  [ -n "$dirs" ] || return 0
  # (hdiutil info: a block per image, its file in "image-path", then a line per device, "/dev/diskN<tab>kind<tab>mount point"; the first one
  # is the whole image. macOS says a path in /private with it or without)
  while IFS=$'\t' read -r dev at; do
    [ -n "$dev" ] || continue
    if image_detach "$dev"; then echo "let go of a disk image that was left: $at"
    else echo "a disk image stays attached: $dev, $at" >&2; bad=1; fi
  done < <(/usr/bin/hdiutil info 2>/dev/null | DIRS="$dirs" awk -F '\t' '
    function ours(p,   i) {
      sub(/^\/private\//, "/", p)
      for (i = 1; i <= n; i++) if (d[i] != "" && index(p, d[i] "/") == 1) return 1
      return 0
    }
    function done() { if (dev != "" && mine) print dev "\t" path; dev = ""; path = ""; mine = 0 }
    BEGIN { n = split(ENVIRON["DIRS"], d, "\n"); for (i = 1; i <= n; i++) sub(/^\/private\//, "/", d[i]) }
    /^=+$/ { done(); next }
    /^image-path[ ]*:/ { path = $0; sub(/^image-path[ ]*: /, "", path); if (ours(path)) mine = 1; next }
    /^\/dev\/disk/ { if (dev == "") dev = $1; if (ours($3)) mine = 1 }
    END { done() }')
  return "$bad"
}
