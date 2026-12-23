#!/usr/bin/env bash
# Copy a tagged release of one of the n-uf libraries cl_audit builds in from source into Vendor/<repo>-<tag>/ and point the build
# at it (Vendor/CL_KIT, Vendor/CL_UI: the tag, its commit and a hash of the copy). The copy is never edited here: a change is a
# pull request to the library, then a new tag, then this script again.
#   scripts/vendor.sh kit v26.11.12        n-uf/cl_kit (the modules shared with cl_quick: logic) -> Vendor/cl_kit-<tag>/, Vendor/CL_KIT
#   scripts/vendor.sh ui v26.12.0          n-uf/cl_ui (the look shared with cl_quick) -> Vendor/cl_ui-<tag>/, Vendor/CL_UI
#   scripts/vendor.sh v26.11.12            the same as `kit v26.11.12` (the form from before cl_ui)
#                                          (any other Vendor/<repo>-* folder is removed; then commit Vendor/)
#   scripts/vendor.sh --check [kit] [ui]   each vendored copy is exactly what its pin recorded (a hash of every file, compared
#                                          here, no network: a build runs it every time, in well under a second); both when none
#                                          is named. A library that CL_KIT_LOCAL or CL_UI_LOCAL points elsewhere (scripts/modules.sh)
#                                          is left out and said so: the build isn't using the vendored copy then
#   scripts/vendor.sh --check-remote [kit] [ui]   what --check was before: fetch the tag, the tag still names the recorded commit,
#                                          and the copy is exactly the tag (network; for a release, a review or a doubt)
#   CL_KIT_REPO=<url or path> ...          another source than https://github.com/n-uf/cl_kit.git (a local clone, for a try)
#   CL_UI_REPO=<url or path> ...           the same for https://github.com/n-uf/cl_ui.git
# The pin is one line: <tag> <commit> <hash>. A pin with no hash (Vendor/CL_KIT before cl_ui) is made whole by vendoring its tag
# again (the copy comes out the same; only the pin changes).
#
# agent-usage (the open-source Rust core of the usage logic, https://github.com/n-uf/agent-usage) is a third piece, vendored as a
# built library, not as source, in its consumer variant: Vendor/AGENT_USAGE is one line `<tag> <sha256 of the library> <sha256 of
# agent_usage.h> <sha256 of agent_usage_direct.h>` (0.2.0's has the module map's hash last: that tag has one library, whose name is
# libagent_usage.a, and one header); the headers are committed in Vendor/agent-usage-<tag>/, the library (about 6 MB, kept there as
# libagent_usage.a) is not (git-ignored): it is fetched from the release asset when missing, and its sha256 is checked either way.
#   scripts/vendor.sh usage                the library is in Vendor/agent-usage-<tag>/ and is the pinned one (fetched when missing)
#   scripts/vendor.sh --check [usage]      the headers and the library are the pinned ones (the library is fetched when missing; a
#                                          build runs this, so builds after the first need no network)
#   AGENT_USAGE_LIB=<path> ...             take the library from this file instead of the release asset (its sha256 is still checked)
#   AGENT_USAGE_LOCAL=<dir> ...            the build uses that folder's library instead (scripts/agent-usage.sh): both forms leave the
#                                          vendored copy out and say so, as --check does for a cl_ui that CL_UI_LOCAL points elsewhere
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"

tmp="$(mktemp -d -t cl_vendor)"
trap 'rm -rf "$tmp"' EXIT

usage() { sed -n '2,/^set -/p' "$0" | sed '$d' >&2; exit 64; }

# usage_ensure: Vendor/AGENT_USAGE is whole, the committed headers are the pinned ones, and Vendor/agent-usage-<tag>/ holds the pinned
# library (fetched, or taken from $AGENT_USAGE_LIB, when it is missing or is another one). Says what it did.
usage_ensure() {
  local pin="$repo/Vendor/AGENT_USAGE" tag libsha hsha msha dir lib got src second asset
  if [ -n "${AGENT_USAGE_LOCAL:-}" ]; then
    echo "vendor: agent-usage is LOCAL (AGENT_USAGE_LOCAL=$AGENT_USAGE_LOCAL): its vendored copy isn't checked, and isn't what is built"; return 0
  fi
  [ -f "$pin" ] || { echo "FAIL: no Vendor/AGENT_USAGE" >&2; return 1; }
  read -r tag libsha hsha msha _ < "$pin"
  # (a tag with two variants has the direct read's header beside agent_usage.h; 0.2.0 has one library and a module map)
  dir="$repo/Vendor/agent-usage-$tag"
  if [ -f "$dir/agent_usage_direct.h" ]; then second=agent_usage_direct.h asset=libagent_usage-mac-consumer.a
  else second=module.modulemap asset=libagent_usage.a; fi
  [ -n "${msha:-}" ] || { echo "FAIL: Vendor/AGENT_USAGE is <tag> <library sha256> <agent_usage.h sha256> <$second sha256>" >&2; return 1; }
  [ -d "$dir" ] || { echo "FAIL: no Vendor/agent-usage-$tag (the headers are committed there)" >&2; return 1; }
  [ "$(shasum -a 256 "$dir/agent_usage.h" 2>/dev/null | cut -d' ' -f1)" = "$hsha" ] \
    || { echo "FAIL: Vendor/agent-usage-$tag/agent_usage.h differs from what Vendor/AGENT_USAGE recorded (never edited here)" >&2; return 1; }
  [ "$(shasum -a 256 "$dir/$second" 2>/dev/null | cut -d' ' -f1)" = "$msha" ] \
    || { echo "FAIL: Vendor/agent-usage-$tag/$second differs from what Vendor/AGENT_USAGE recorded (never edited here)" >&2; return 1; }
  lib="$dir/libagent_usage.a"
  if [ -f "$lib" ] && [ "$(shasum -a 256 "$lib" | cut -d' ' -f1)" = "$libsha" ]; then
    echo "vendor: Vendor/agent-usage-$tag matches its pin (library, agent_usage.h, $second)"; return 0
  fi
  rm -f "$lib"
  src="${AGENT_USAGE_LIB:-}"
  got="$tmp/libagent_usage.a"
  if [ -n "$src" ]; then
    [ -f "$src" ] || { echo "FAIL: AGENT_USAGE_LIB=$src is not a file" >&2; return 1; }
    cp "$src" "$got"
  else
    src="https://github.com/n-uf/agent-usage/releases/download/$tag/$asset"
    echo "vendor: fetching $src"
    curl -fsSL --retry 2 -o "$got" "$src" || { echo "FAIL: could not fetch $src (AGENT_USAGE_LIB=<path> takes a local build)" >&2; return 1; }
  fi
  [ "$(shasum -a 256 "$got" | cut -d' ' -f1)" = "$libsha" ] \
    || { echo "FAIL: the library from $src is not the pinned one (sha256 $(shasum -a 256 "$got" | cut -d' ' -f1), Vendor/AGENT_USAGE says $libsha)" >&2; return 1; }
  mv "$got" "$lib" || { echo "FAIL: could not put the library at $lib" >&2; return 1; }
  [ "$(shasum -a 256 "$lib" | cut -d' ' -f1)" = "$libsha" ] || { echo "FAIL: $lib is not the pinned library after the move" >&2; rm -f "$lib"; return 1; }
  echo "vendor: Vendor/agent-usage-$tag/libagent_usage.a from $src, sha256 checked"
}

# side SIDE: what one library is called here (lib), where its pin and copies are, where it comes from, what a tag must hold
side() {
  case "$1" in
    kit) lib=cl_kit; pin="$repo/Vendor/CL_KIT"; src="${CL_KIT_REPO:-https://github.com/n-uf/cl_kit.git}"
         required=(scripts/modules.sh Checks/run.sh) ;;
    ui)  lib=cl_ui;  pin="$repo/Vendor/CL_UI";  src="${CL_UI_REPO:-https://github.com/n-uf/cl_ui.git}"
         required=(scripts/modules.sh Sources) ;;
    *) echo "not a library here: $1 (kit, ui)" >&2; exit 64 ;;
  esac
}

# fetch TAG: the tag's tree into $tmp/tree (without .github: the library's own CI), its commit into $commit
fetch() {
  local tag="$1"
  [[ "$tag" =~ ^v[0-9]{2}\.[0-9]{1,2}\.[0-9]+$ ]] || { echo "not a $lib tag (vYY.M.R): $tag" >&2; exit 64; }
  rm -rf "$tmp/git" "$tmp/tree"
  git init -q "$tmp/git"
  git -C "$tmp/git" fetch -q --depth 1 "$src" "refs/tags/$tag:refs/tags/$tag" || { echo "no tag $tag in $src" >&2; exit 1; }
  commit="$(git -C "$tmp/git" rev-parse "refs/tags/$tag^{commit}")"
  mkdir -p "$tmp/tree"
  git -C "$tmp/git" archive "refs/tags/$tag" | tar -x -C "$tmp/tree"
  rm -rf "$tmp/tree/.github"
  local r; for r in "${required[@]}"; do [ -e "$tmp/tree/$r" ] || { echo "$tag has no $r" >&2; exit 1; }; done
}

# tree_hash DIR: one hash of every file under DIR (its path, its content and whether it is executable, not the full mode: a checkout
# under umask 002 makes 664 files, git keeps only 644 and 755; a link by what it points at). Left out:
# the folders a run makes at the copy's top (./build, ./.work, ./Checks/.work: only there, so a folder of the library's own
# with such a name counts) and .DS_Store anywhere. shasum and stat take the files in a few batches, so this is the fast way
# to compare a copy with its tag.
tree_hash() {
  local skip=( \( -path ./build -o -path ./.work -o -path ./Checks/.work -o -name .DS_Store \) -prune -o )
  ( cd "$1" && {
      find . "${skip[@]}" -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256
      find . "${skip[@]}" -type f -perm -u+x -print0 | LC_ALL=C sort -z | while IFS= read -r -d '' x; do printf 'X %s\n' "$x"; done
      find . "${skip[@]}" -type l -print0 | LC_ALL=C sort -z | while IFS= read -r -d '' l; do printf 'L %s %s\n' "$(readlink "$l")" "$l"; done
    } | shasum -a 256 | cut -d' ' -f1 )
}

# the sides --check and --check-remote look at: the ones named, or both
sides_of() { if [ "$#" -gt 0 ]; then printf '%s\n' "$@"; else printf '%s\n' kit ui usage; fi; }

mode="${1:-}"
case "$mode" in
  --check)
    shift
    bad=0
    for s in $(sides_of "$@"); do
      if [ "$s" = usage ]; then usage_ensure || bad=1; continue; fi
      side "$s"
      if [ "$s" = ui ] && [ -n "${CL_UI_LOCAL:-}" ]; then
        echo "vendor: cl_ui is LOCAL (CL_UI_LOCAL=$CL_UI_LOCAL): its vendored copy isn't checked, and isn't what is built"; continue
      fi
      if [ "$s" = kit ] && [ -n "${CL_KIT_LOCAL:-}" ]; then
        echo "vendor: cl_kit is LOCAL (CL_KIT_LOCAL=$CL_KIT_LOCAL): its vendored copy isn't checked, and isn't what is built"; continue
      fi
      [ -f "$pin" ] || { echo "FAIL: no ${pin#"$repo"/}: run scripts/vendor.sh $s <tag>" >&2; bad=1; continue; }
      read -r tag want hash _ < "$pin"
      [ -n "${hash:-}" ] || { echo "FAIL: ${pin#"$repo"/} names no hash: run scripts/vendor.sh $s $tag (the copy comes out the same)" >&2; bad=1; continue; }
      dir="$repo/Vendor/$lib-$tag"
      [ -d "$dir" ] || { echo "FAIL: no Vendor/$lib-$tag: run scripts/vendor.sh $s $tag" >&2; bad=1; continue; }
      if [ "$(tree_hash "$dir")" = "$hash" ]; then
        echo "vendor: Vendor/$lib-$tag matches its pin (${want:0:12})"
      else
        echo "FAIL: Vendor/$lib-$tag differs from what ${pin#"$repo"/} recorded (it is never edited here: take the change to $lib, tag it, vendor the tag)" >&2; bad=1
      fi
    done
    exit $bad ;;
  --check-remote)
    shift
    bad=0
    for s in $(sides_of "$@"); do
      if [ "$s" = usage ]; then echo "vendor: agent-usage is a built release asset: --check (sha256) is its check"; continue; fi
      side "$s"
      [ -f "$pin" ] || { echo "FAIL: no ${pin#"$repo"/}" >&2; bad=1; continue; }
      read -r tag want _ < "$pin"
      fetch "$tag"
      [ "$commit" = "$want" ] || { echo "FAIL: $tag is $commit in $src, ${pin#"$repo"/} says $want" >&2; bad=1; continue; }
      if diff -r -q -x .work -x build -x .DS_Store "$tmp/tree" "$repo/Vendor/$lib-$tag"; then
        echo "vendor: Vendor/$lib-$tag is exactly $tag ($commit) in $src"
      else
        echo "FAIL: Vendor/$lib-$tag differs from $tag in $src (it is never edited here)" >&2; bad=1
      fi
    done
    exit $bad ;;
  "" | -*) usage ;;
  usage) usage_ensure; exit $? ;;
  kit | ui) side "$mode"; shift; tag="${1:?usage: scripts/vendor.sh $mode <tag>}" ;;
  *) side kit; tag="$mode" ;;      # the old form: scripts/vendor.sh <tag> is cl_kit's
esac

fetch "$tag"
hash="$(tree_hash "$tmp/tree")"
for old in "$repo"/Vendor/"$lib"-*; do [ -e "$old" ] && rm -rf "$old"; done
mkdir -p "$repo/Vendor"
mv "$tmp/tree" "$repo/Vendor/$lib-$tag"
printf '%s %s %s\n' "$tag" "$commit" "$hash" > "$pin"
echo "vendored $lib $tag ($commit, from $src) into Vendor/$lib-$tag; commit Vendor/ (git add -A Vendor)"
