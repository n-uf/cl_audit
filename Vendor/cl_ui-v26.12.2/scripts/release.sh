#!/usr/bin/env bash
# Tags a cl_ui release: the calver tag vYY.M.R (R restarts each month) on main, once the gallery is green and the CHANGELOG has
# the entry. As cl_kit does it, the release itself is a pull request that sets VERSION and adds the CHANGELOG entry; this runs
# after that pull request is merged, on a main that is origin's, and tags that commit. Tags are never moved or reused.
#   scripts/release.sh --dry-run   run every check, tag nothing
#   scripts/release.sh             run every check, then tag v<VERSION> here (local); the line that pushes it is printed
# It never pushes and publishes nothing: cl_ui has no GitHub Release, only tags (each app vendors a tag: scripts/vendor.sh ui).
# Before a tag, the apps' touched render prefixes must have been tried against it with CL_UI_LOCAL (CLAUDE.md): this can't
# check that, it only says so.
set -euo pipefail
cd "$(dirname "$0")/.."

dry=0
for a in "$@"; do
  case "$a" in
    --dry-run) dry=1 ;;
    *) echo "unknown option $a (--dry-run)" >&2; exit 64 ;;
  esac
done

version="$(tr -d '[:space:]' < VERSION)"
if [[ ! $version =~ ^[0-9]{2}\.[0-9]{1,2}\.[0-9]+$ ]]; then
  echo "VERSION \"$version\" is not YY.M.R (such as 26.12.0)" >&2; exit 1
fi
tag="v$version"

# A clean main that is origin's, so the tag names a commit that is merged and pushed
[ "$(git rev-parse --abbrev-ref HEAD)" = main ] || { echo "release from main" >&2; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "commit or stash your changes first" >&2; exit 1; }
git fetch -q origin main || { echo "couldn't fetch origin's main" >&2; exit 1; }
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || { echo "main isn't origin/main: pull (rebase) or push first" >&2; exit 1; }

# The tag is new, and newer than every tag so far
if git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then echo "$tag is already tagged" >&2; exit 1; fi
git fetch -q --tags origin || { echo "couldn't fetch origin's tags" >&2; exit 1; }
if git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then echo "$tag is already tagged (on origin)" >&2; exit 1; fi
latest="$(git tag -l 'v[0-9]*' | sed 's/^v//' | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)"
if [ -n "$latest" ]; then
  newest="$(printf '%s\n%s\n' "$latest" "$version" | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)"
  [ "$newest" = "$version" ] || { echo "VERSION $version isn't newer than the tag v$latest" >&2; exit 1; }
fi

# The CHANGELOG has an entry for this VERSION (a "## <VERSION>" heading with something under it)
notes="$(awk -v h="## $version" '$0 == h {f=1; next} /^## /{f=0} f' CHANGELOG.md | sed '/^[[:space:]]*$/d')"
[ -n "$notes" ] || { echo "CHANGELOG.md has no entry under \"## $version\"; add it first" >&2; exit 1; }

# The gallery is green: cl_ui lints and compiles, and every control draws in every face
echo "gallery…"
scripts/gallery.sh

# CI agrees: the gallery workflow ran on this very commit and succeeded (a red, a running or a missing run refuses)
command -v gh >/dev/null || { echo "gh isn't installed: it reads the gallery workflow's run for this commit" >&2; exit 1; }
ci="$(gh run list --commit "$(git rev-parse HEAD)" --workflow gallery.yml --json conclusion --jq '.[0].conclusion // ""')" \
  || { echo "couldn't read the gallery workflow's runs (gh)" >&2; exit 1; }
[ "$ci" = success ] || { echo "the gallery workflow hasn't succeeded on $(git rev-parse --short HEAD) (${ci:-no finished run}): wait for it, or fix it" >&2; exit 1; }

if [ $dry = 1 ]; then echo "dry run: would tag $tag on $(git rev-parse --short HEAD); nothing tagged"; exit 0; fi
git tag -a "$tag" -m "cl_ui $version"
echo "tagged $tag on $(git rev-parse --short HEAD) (local)"
echo "push it:   git push origin $tag"
echo "reminder:  the apps' touched render prefixes against this tag (CL_UI_LOCAL) are the release check; then, in each app: scripts/vendor.sh ui $tag"
