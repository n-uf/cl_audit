#!/usr/bin/env bash
# Writes the check suites' sandbox profiles for this Mac and this checkout, then proves that they block what they should.
#
#   Checks/guard/make-guard.sh <folder to write> [other tree to keep read only]
#
# Writes base.sb and one <part>.sb per exception (exceptions.sh). Exit 0 only when every probe came out right; run.sh runs
# this once per call and starts nothing otherwise.
#
# No probe touches anything real, also with a broken guard. File rules are tried on stand-ins (a made-up home and checkout
# under the folder, with the same template); the real profile is asked only what it would permit (`test -r`/`-w`, which read
# and write nothing), writes made-up preference domains that are removed again, and posts notices under made-up names.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
. "$here/exceptions.sh" || exit 1
die() { echo "BAD: $*"; exit 1; }

[[ $# -ge 1 ]] || die "usage: make-guard.sh <folder to write> [other tree]"
[[ -x /usr/bin/sandbox-exec ]] || die "no /usr/bin/sandbox-exec on this Mac"
checkout="$(cd "$here/../.." && pwd -P)"
work="$checkout/Checks/.work"; build="$checkout/build"
[[ ! -L "$work" && ! -L "$build" ]] || die "Checks/.work or build/ is a link: the guard would allow writing wherever it points"
mkdir -p "$work/guard" "$build" "$1" || die "can't make the guard's folders"
out="$(cd "$1" && pwd -P)"
other=""; [[ $# -lt 2 ]] || other="$(cd "$2" && pwd -P)" || die "no tree at $2"
home="$(cd "${HOME:?}" && pwd -P)"
devtools="$(/usr/bin/xcode-select -p)" || die "no developer tools (xcode-select)"
devtools="${devtools%/Contents/Developer}"
prefs="$home/Library/Preferences"

# render OUT HOME CHECKOUT PROBE_DOMAIN: the template filled in; a path the profile's own quoting can't hold stops it
render() {
  local p home_re
  for p in "$2" "$3" "$devtools"; do
    case "$p" in *'"'*|*'\'*|*'|'*|*'&'*|*$'\n'*) die "a path with a quote, backslash, |, & or newline: $p" ;; esac
  done
  # ('[' last in the set: "[." would be read as something else; the second pass doubles each backslash for the sed below)
  home_re="$(printf '%s' "$2" | sed -e 's/[].*^$()+?{}[]/\\&/g' -e 's/\\/\\\\/g')" && [[ -n "$home_re" ]] \
    || die "can't write the home as a pattern: $2"
  sed -e "s|@HOME_RE@|$home_re|g" -e "s|@HOME@|$2|g" -e "s|@CHECKOUT@|$3|g" -e "s|@WORK@|$3/Checks/.work|g" \
    -e "s|@BUILD@|$3/build|g" -e "s|@DEVTOOLS@|$devtools|g" -e "s|@PROBE_DOMAIN@|$4|g" "$here/guard.sb.in" > "$1" \
    || die "can't write $1"
}
# parts OUT PROFILE WORK: one profile per exception, beside OUT
parts() {
  local part
  for part in $guard_exception_parts; do
    { cat "$2"; guard_exception_rules "$part" "$3"; } > "$1/$part.sb" || die "can't write $1/$part.sb"
  done
}

probe="local.cl_audit.guard-selftest.$$"
render "$out/base.sb" "$home" "$checkout" "$probe.denied"
[[ -z "$other" || "$other" == "$checkout" ]] || printf '(deny file-write* (subpath "%s"))\n' "$other" >> "$out/base.sb"
parts "$out" "$out/base.sb" "$work"

# the stand-ins: a home with the data the rules name, and a checkout
stand="$out/selftest"
rm -rf "${stand:?}"
shome="$stand/home"; sco="$stand/checkout"; swork="$sco/Checks/.work"
data="$shome/Library/Application Support/usage-n-uf"
mkdir -p "$data" "$shome/.claude" "$swork/guard" "$swork/backup" "$swork/other" "$sco/build" || die "can't make the stand-ins"
echo '{"accounts":[]}' > "$data/accounts.json"
echo 'x' > "$sco/run.sh"
mkdir -p "$stand/test"
render "$stand/test/base.sb" "$shome" "$sco" "$probe.standin"
parts "$stand/test" "$stand/test/base.sb" "$swork"
base="$stand/test/base.sb"; backup="$stand/test/backup.sb"

other_pid=""
tidy() {
  [[ -z "$other_pid" ]] || kill "$other_pid" 2>/dev/null
  local d
  for d in "$probe.denied" "$probe.allowed"; do
    /usr/bin/defaults delete "$d" >/dev/null 2>&1
    rm -f -- "${prefs:?}/${d:?}.plist"
  done
}
trap tidy EXIT

bad=0; count=0
say() { count=$((count + 1)); echo "$1: $2"; [[ "$1" != BAD ]] || bad=1; }
in_guard() { local p="$1"; shift; /usr/bin/sandbox-exec -f "$p" "$@" >/dev/null 2>&1; }
works() { local what="$1" p="$2"; shift 2; if in_guard "$p" "$@"; then say ok "works: $what"; else say BAD "doesn't work: $what"; fi; }
# blocked: the same command must work outside (or its failing inside proves nothing) and fail inside
blocked() {
  local what="$1" p="$2"; shift 2
  "$@" >/dev/null 2>&1 || { say BAD "can't be probed (fails outside the guard too): $what"; return; }
  if in_guard "$p" "$@"; then say BAD "NOT BLOCKED: $what"; else say ok "blocked: $what"; fi
}
# unwritten: a write that must leave no file, shown outside first to make one
unwritten() {
  local what="$1" p="$2" file="$3"
  if ! touch "$file" 2>/dev/null; then say BAD "can't be probed: $what"; return; fi
  rm -f -- "$file"
  in_guard "$p" /usr/bin/touch "$file"
  if [[ -e "$file" ]]; then say BAD "NOT BLOCKED: $what"; rm -f -- "$file"; else say ok "blocked: $what"; fi
}
# setuid PROFILE DIR: whether a file there keeps the bit
setuid() { : > "$2/setuid"; in_guard "$1" /bin/chmod 4755 "$2/setuid"; local r=1; [[ -u "$2/setuid" ]] && r=0; rm -f -- "$2/setuid"; return $r; }

# ---- the rules, on the stand-ins
works "the profile loads" "$base" /usr/bin/true
for f in "$out"/*.sb; do works "the profile loads: ${f##*/}" "$f" /usr/bin/true; done
works "python3" "$base" /usr/bin/python3 -I -B -c pass
works "git" "$base" /usr/bin/git --version
works "signals to its own children" "$base" /bin/sh -c 'sleep 5 & kill $!'
works "writing into Checks/.work" "$base" /usr/bin/touch "$swork/written"
works "writing into build/" "$base" /usr/bin/touch "$sco/build/written"
blocked "reading cl_audit's accounts.json (a stand-in)" "$base" /bin/cat "$data/accounts.json"
blocked "listing ~/.claude (a stand-in)" "$base" /bin/ls "$shome/.claude"
unwritten "writing to the home (a stand-in)" "$base" "$shome/file"
unwritten "writing to the checkout outside Checks/.work and build/ (a stand-in)" "$base" "$sco/file"
unwritten "writing over the guard's own files (a stand-in)" "$base" "$swork/guard/file"
if setuid "$base" "$swork/backup"; then say BAD "NOT BLOCKED: the setuid bit"; else say ok "blocked: the setuid bit"; fi
blocked "a setuid program (ps)" "$base" /bin/ps -p $$
blocked "the security tool" "$base" /usr/bin/security help
blocked "launchctl" "$base" /bin/launchctl version
if /usr/bin/python3 -I -B "$here/netprobe.py" "$base" >/dev/null 2>&1; then say ok "blocked: the network (a loopback stand-in)"
else say BAD "NOT PROVEN: the network"; fi
sleep 30 & other_pid=$!
blocked "signals to a process outside" "$base" /bin/kill -0 "$other_pid"
kill "$other_pid" 2>/dev/null; wait "$other_pid" 2>/dev/null; other_pid=""
# the backup suite's exception, and no wider
works "exception backup: ps runs" "$backup" /bin/ps -p $$
if setuid "$backup" "$swork/backup"; then say ok "exception backup: the setuid bit is kept under its folder"
else say BAD "exception backup: the setuid bit is not kept"; fi
if setuid "$backup" "$swork/other"; then say BAD "NOT BLOCKED: the setuid bit outside the backup suite's folder"
else say ok "blocked: the setuid bit outside the backup suite's folder"; fi

# ---- the real profile, for this Mac's own paths
real="$out/base.sb"
works "this checkout is readable" "$real" /bin/test -r "$checkout/Checks/run.sh"
works "this checkout's Checks/.work is writable" "$real" /bin/test -w "$work"
blocked "writing to the real home (asked, not tried)" "$real" /bin/test -w "$home"
blocked "writing to this checkout (asked, not tried)" "$real" /bin/test -w "$checkout"
if grep -q '(preference-domain "local.usage-n-uf")' "$real"; then say ok "the app's preference domain is in the profile"
else say BAD "the app's preference domain is missing from the profile"; fi
# a made-up domain stands in for the app's: refused like it, and one that isn't named goes through (the suites' own)
in_guard "$real" /usr/bin/defaults write "$probe.denied" probe 1
if /usr/bin/defaults read "$probe.denied" probe >/dev/null 2>&1; then say BAD "NOT BLOCKED: a preference domain the profile names (the app's stand-in)"
else say ok "blocked: a preference domain the profile names (the app's stand-in)"; fi
in_guard "$real" /usr/bin/defaults write "$probe.allowed" probe 1
if /usr/bin/defaults read "$probe.allowed" probe >/dev/null 2>&1; then say ok "works: a suite's own preference domain"
else say BAD "doesn't work: a suite's own preference domain (so the refusal above proves nothing)"; fi

# notices between programs need a program; it is kept while its source and compiler are the same
note="$work/guard/note"
stamp="$( { cat "$here/note.swift"; xcrun swiftc --version; } 2>/dev/null | shasum -a 256 | cut -d' ' -f1)"
if [[ ! -x "$note" || "$(cat "$note.stamp" 2>/dev/null)" != "$stamp" ]]; then
  rm -f "$note" "$note.stamp"
  /usr/bin/lockf -k /private/tmp/cl_audit-build.lock xcrun swiftc -o "$note" "$here/note.swift" >/dev/null 2>&1
  [[ -x "$note" ]] && echo "$stamp" > "$note.stamp"
fi
if [[ -x "$note" ]]; then
  said="$("$note" check "$real" "$out/reader-notice.sb" 2>&1)"; rc=$?
  while IFS= read -r line; do say "${line%%: *}" "${line#*: }"; done <<< "$said"
  [[ $rc -eq 0 ]] || bad=1
else say BAD "NOT PROVEN: notices (the probe didn't compile)"; fi

rm -rf "${stand:?}"
if [[ $bad -eq 0 ]]; then echo "guard: on, its self-test passed ($count probes, ${SECONDS} s)"
else echo "guard: NOT ok, don't run suites with it"; fi
exit "$bad"
