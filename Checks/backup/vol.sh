#!/usr/bin/env bash
# A small HFS+ disk image (no clones there) mounted inside the work folder, to try the cross-volume fallback.
#   WORK_BACKUP=Checks/.work/backup backup/vol.sh up|down
set -euo pipefail
dir="${WORK_BACKUP:?set WORK_BACKUP to Checks/.work/backup}"
case "$dir" in */Checks/.work/backup) ;; *) echo "refusing: $dir" >&2; exit 2 ;; esac
. "$(cd "$(dirname "$0")" && pwd)/../support/images.sh"
case "${1:-}" in
  up)
    # (one an earlier run left there, cut off before its "down")
    images_let_go "$dir"
    rm -f "$dir/vol.dmg"; mkdir -p "$dir/vol"
    image_try create -size 300m -fs HFS+ -volname bktestvol -ov "$dir/vol.dmg"
    image_try attach "$dir/vol.dmg" -mountpoint "$dir/vol" -nobrowse || { images_let_go "$dir"; exit 1; }
    echo up ;;
  down)
    images_let_go "$dir" && rm -f "$dir/vol.dmg" && echo down ;;
  *) echo "usage: vol.sh up|down" >&2; exit 64 ;;
esac
