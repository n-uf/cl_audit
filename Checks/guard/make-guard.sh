#!/usr/bin/env bash
# Writes the check suites' sandbox profiles for this Mac and this checkout, then proves that they block what they should.
#
#   Checks/guard/make-guard.sh <folder to write> [other tree to keep read only]
#
# Writes base.sb and one <part>.sb per exception (exceptions.sh). Exit 0 only when every probe came out right; run.sh runs
# this once per call and starts nothing otherwise. Checks/guard/mutate.py takes the profile's rules out one at a time and
# shows that this goes red for each.
#
# No probe touches anything real, also with a broken guard. File rules are tried on stand-ins (a made-up home, system
# folders, temporary folder and checkout, with the same template). Programs are started suspended and killed before they
# run. Mach services are looked up without a word to them. Preference writes and reads use made-up domains, removed again;
# notices, made-up names. Opening and quitting are tried on a stand-in app of its own (background only, gone within
# seconds). What the real profile says about real paths and names is only asked (the kernel's answer; nothing is done).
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
[[ "$other" != "$checkout" ]] || other=""
home="$(cd "${HOME:?}" && pwd -P)"
devtools="$(cd "$(/usr/bin/xcode-select -p)" && pwd -P)" || die "no developer tools (xcode-select)"
temp="$(cd "$(/usr/bin/getconf DARWIN_USER_TEMP_DIR)" && pwd -P)" || die "no temporary folder (getconf)"
prefs="$home/Library/Preferences"

# a path the profile's own quoting (or the sed below) can't hold stops everything
for p in "$home" "$checkout" "$other" "$out" "$devtools" "$temp"; do
  case "$p" in *'"'*|*'\'*|*'|'*|*'&'*|*$'\n'*) die "a path with a quote, backslash, |, & or newline: $p" ;; esac
done

# pattern PATH: PATH as a regular expression ('[' last in the set: "[." would be read as something else), its backslashes
# doubled for the sed that puts it in
pattern() { printf '%s' "$1" | sed -e 's/[].*^$()+?{}[]/\\&/g' -e 's/\\/\\\\/g'; }
# leading HOME TEMP PATH...: the folders inside the home or the temporary folder that lead to each PATH: each may be looked
# up, none listed
leading() {
  local h="$1" t="$2" p; shift 2
  for p in "$@"; do
    while p="$(dirname "$p")"; [[ "$p" != / ]]; do
      case "$p/" in "$h"/*|"$t"/*) printf '(allow file-read-metadata (literal "%s"))\n' "$p" ;; esac
    done
  done | sort -u
}
# render OUT HOME ROOT TEMP CHECKOUT PROBE_DOMAIN: the template filled in (ROOT: what stands before /Library, /opt and
# /Applications; empty for the real ones)
render() {
  local temp_re
  temp_re="$(pattern "$4")" && [[ -n "$temp_re" ]] || die "can't write the temporary folder as a pattern: $4"
  leading "$2" "$4" "$5" "$4/cl_audit-checks-0" "$devtools" > "$1.up" || die "can't write $1.up"
  sed -e "/^@UP@\$/r $1.up" -e '/^@UP@$/d' \
    -e "s|@HOME@|$2|g" -e "s|@ROOT@|$3|g" -e "s|@TEMP_RE@|$temp_re|g" -e "s|@TEMP@|$4|g" -e "s|@CHECKOUT@|$5|g" \
    -e "s|@WORK@|$5/Checks/.work|g" -e "s|@BUILD@|$5/build|g" -e "s|@DEVTOOLS@|$devtools|g" -e "s|@PROBE_DOMAIN@|$6|g" \
    "$here/guard.sb.in" > "$1" || die "can't write $1"
  rm -f "$1.up"
}

id=$$
made="local.cl_audit.guard-selftest.$id"                 # the made-up preference domains start with this
own="cl-audit-guard-selftest-$id"                        # …and these, as a suite's own names do
domains=("$made.denied" "$made.unreadable" "$made.readable" "$own" "cl_audit-guard-selftest-$id"
         "capbar.guard-selftest.$id" "capwidget.guard-selftest.$id")

rm -f -- "$out"/*.sb
render "$out/base.sb" "$home" "" "$temp" "$checkout" "$made.unreadable"
if [[ -n "$other" ]]; then
  { printf '(deny file-write* (subpath "%s"))\n(allow file-read* (subpath "%s"))\n' "$other" "$other"
    leading "$home" "$temp" "$other"; } >> "$out/base.sb"
fi
for part in $guard_exception_parts; do
  { cat "$out/base.sb"; guard_exception_rules "$part" "$work"; } > "$out/$part.sb" || die "can't write $out/$part.sb"
done

# ---- the probe (compiled once; kept while its source and compiler are the same)
probe="$work/guard/probe"
stamp="$( { cat "$here/probe.m"; xcrun clang --version; } 2>/dev/null | shasum -a 256 | cut -d' ' -f1)"
if [[ ! -x "$probe" || "$(cat "$probe.stamp" 2>/dev/null)" != "$stamp" ]]; then
  rm -f "$probe" "$probe.stamp"
  /usr/bin/lockf -k /private/tmp/cl_audit-build.lock \
    xcrun clang -fobjc-arc -framework Foundation -framework AppKit -o "$probe" "$here/probe.m" >/dev/null 2>&1
  [[ -x "$probe" ]] && echo "$stamp" > "$probe.stamp"
fi
[[ -x "$probe" ]] || die "the probe didn't compile"

# ---- the stand-ins
stand="$out/selftest"; chome="$work/selftest-home.$id"; app="$stand/StandIn.app"
rtemp="$temp/cl_audit-checks-$id"          # a folder of this run's own in the shared temporary folder, as run.sh makes one
other_pid=""
stop_stand_in() { local p; for p in $(pgrep -f "$app/Contents/MacOS/StandIn" 2>/dev/null); do kill "$p" 2>/dev/null; done; }
tidy() {
  [[ -z "$other_pid" ]] || kill "$other_pid" 2>/dev/null
  local d
  for d in "${domains[@]}"; do
    /usr/bin/defaults delete "$d" >/dev/null 2>&1
    rm -f -- "${prefs:?}/${d:?}.plist"
  done
  if [[ -d "$app" ]]; then
    stop_stand_in
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$app" >/dev/null 2>&1
  fi
  rm -rf "${stand:?}" "${chome:?}" "${rtemp:?}"
}
trap tidy EXIT
trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP

rm -rf "${stand:?}" "${chome:?}"
mkdir -p "$rtemp" || die "can't make a folder in the temporary folder"
shome="$stand/home"; sroot="$stand/root"; stemp="$stand/temp"; sco="$stand/checkout"; swork="$sco/Checks/.work"
data="$shome/Library/Application Support/usage-n-uf"
managed="$sroot/Library/Application Support/ClaudeCode"; mdm="$sroot/Library/Managed Preferences"
mkdir -p "$data" "$shome/Library/Logs/Claude" "$managed" "$mdm" "$sroot/opt" "$sroot/Applications" "$sroot/System/Applications" \
  "$stemp/cl_audit-checks-1" "$swork/guard" "$swork/backup" "$swork/other" "$sco/build" "$chome" || die "can't make the stand-ins"
for f in "$data/accounts.json" "$shome/Library/Logs/Claude/main.log" "$managed/managed-settings.json" "$mdm/managed.plist" \
    "$stemp/usage-n-uf-login.command" "$sco/run.sh"; do echo x > "$f" || die "can't write a stand-in"; done
for f in "$sroot/Applications/tool" "$sroot/System/Applications/tool"; do
  printf '#!/bin/sh\nexit 0\n' > "$f" && chmod 755 "$f" || die "can't write a stand-in program"
done
render "$stand/test.sb" "$shome" "$sroot" "$stemp" "$sco" "$made.unreadable"
{ cat "$stand/test.sb"; guard_exception_rules backup "$swork"; } > "$stand/test-backup.sb" || die "can't write the stand-ins' profile"
base="$stand/test.sb"; backup="$stand/test-backup.sb"; real="$out/base.sb"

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
# The probe's own roles, queued and run in one go outside and one go inside: queue refused|allowed LABEL VERB FIELD...
q_want=(); q_what=(); q_line=()
queue() { q_want+=("$1"); q_what+=("$2"); shift 2; local IFS=$'\t'; q_line+=("$*"); }
run_queue() {   # run_queue PROFILE
  local outside inside i verb
  outside=($(printf '%s\n' "${q_line[@]}" | "$probe" batch 2>/dev/null))
  inside=($(printf '%s\n' "${q_line[@]}" | /usr/bin/sandbox-exec -f "$1" "$probe" batch 2>/dev/null))
  for i in "${!q_line[@]}"; do
    verb="${q_line[$i]%%$'\t'*}"
    if [[ "${q_want[$i]}" == allowed ]]; then
      if [[ "${inside[$i]:-}" == 0 ]]; then say ok "works: ${q_what[$i]}"; else say BAD "doesn't work: ${q_what[$i]}"; fi
    elif [[ "${outside[$i]:-}" != 0 ]]; then
      # (a service this macOS doesn't have: the rule that names it is still asked about)
      [[ "$verb" == mach && "${outside[$i]:-}" == 2 ]] || say BAD "can't be probed (fails outside the guard too): ${q_what[$i]}"
    elif [[ "${inside[$i]:-}" == 1 ]]; then say ok "blocked: ${q_what[$i]}"
    elif [[ "${inside[$i]:-}" == 0 ]]; then say BAD "NOT BLOCKED: ${q_what[$i]}"
    else say BAD "can't be probed (no answer inside the guard): ${q_what[$i]}"; fi
  done
  q_want=(); q_what=(); q_line=()
}

for f in "$out"/*.sb; do works "the profile loads: ${f##*/}" "$f" /usr/bin/true; done
works "the profile loads (stand-ins)" "$base" /usr/bin/true
works "python3" "$base" /usr/bin/python3 -I -B -c pass
works "git" "$base" /usr/bin/git --version
works "signals to its own children" "$base" /bin/sh -c 'sleep 5 & kill $!'

# ---- files, on the stand-ins
works "reading this checkout (a stand-in)" "$base" /bin/cat "$sco/run.sh"
works "writing into Checks/.work" "$base" /usr/bin/touch "$swork/written"
works "writing into build/" "$base" /usr/bin/touch "$sco/build/written"
works "writing into the run's temporary folder" "$base" /usr/bin/touch "$stemp/cl_audit-checks-1/written"
blocked "reading cl_audit's accounts.json (a stand-in)" "$base" /bin/cat "$data/accounts.json"
blocked "the date and size of accounts.json (a stand-in)" "$base" /usr/bin/stat "$data/accounts.json"
blocked "reading the Claude app's log (a stand-in)" "$base" /bin/cat "$shome/Library/Logs/Claude/main.log"
blocked "listing the home (a stand-in)" "$base" /bin/ls "$shome"
unwritten "writing to the home (a stand-in)" "$base" "$shome/file"
blocked "reading the managed Claude Code settings (a stand-in)" "$base" /bin/cat "$managed/managed-settings.json"
unwritten "writing the managed Claude Code settings (a stand-in)" "$base" "$managed/file"
blocked "reading the managed preferences (a stand-in)" "$base" /bin/cat "$mdm/managed.plist"
unwritten "writing the managed preferences (a stand-in)" "$base" "$mdm/file"
blocked "reading the shared temporary folder (a stand-in)" "$base" /bin/cat "$stemp/usage-n-uf-login.command"
unwritten "writing into the shared temporary folder (a stand-in)" "$base" "$stemp/file"
unwritten "writing under /opt (a stand-in)" "$base" "$sroot/opt/file"
unwritten "writing under /Applications (a stand-in)" "$base" "$sroot/Applications/file"
unwritten "writing to the checkout outside Checks/.work and build/ (a stand-in)" "$base" "$sco/file"
unwritten "writing over the guard's own files (a stand-in)" "$base" "$swork/guard/file"
# setuid PROFILE DIR: whether a file there keeps the bit
setuid() { : > "$2/setuid"; in_guard "$1" /bin/chmod 4755 "$2/setuid"; local r=1; [[ -u "$2/setuid" ]] && r=0; rm -f -- "$2/setuid"; return $r; }
if setuid "$base" "$swork/backup"; then say BAD "NOT BLOCKED: the setuid bit"; else say ok "blocked: the setuid bit"; fi
# the backup suite's exception, and no wider
works "exception backup: ps runs" "$backup" /bin/ps -p $$
if setuid "$backup" "$swork/backup"; then say ok "exception backup: the setuid bit is kept under its folder"
else say BAD "exception backup: the setuid bit is not kept"; fi
if setuid "$backup" "$swork/other"; then say BAD "NOT BLOCKED: the setuid bit outside the backup suite's folder"
else say ok "blocked: the setuid bit outside the backup suite's folder"; fi

# ---- programs, services and what may only be asked, on the stand-ins' profile
queue allowed "starting a program" spawn /usr/bin/true
blocked "a setuid program (ps)" "$base" /bin/ps -p $$
for p in /usr/bin/security /bin/launchctl /usr/bin/open /usr/bin/osascript /usr/bin/killall /usr/bin/pkill /usr/bin/pbcopy \
    /usr/bin/afplay /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
    "$sroot/Applications/tool" "$sroot/System/Applications/tool"; do
  queue refused "starting ${p#"$sroot"}" spawn "$p"
done
for n in com.apple.SecurityServer com.apple.secd com.apple.securityd.xpc com.apple.security.agent com.apple.pasteboard.1 \
    com.apple.audio.audiohald com.apple.audio.coreaudiod com.apple.audio.SystemSoundServer-OSX com.apple.usernoted.client \
    com.apple.usernotifications.usernotificationservice "com.apple.distributed_notifications@Uv3" \
    com.apple.coreservices.appleevents com.apple.lsd.open com.apple.lsd.openurl com.apple.lsd.modifydb com.apple.xpc.smd \
    com.apple.backgroundtaskmanagementagent com.apple.chrono.widgetcenterconnection com.apple.dock.server; do
  queue refused "the service $n (asked)" ask mach-lookup mach "$n"
  queue refused "looking up $n" mach "$n"
done
queue refused "opening an app, a file or a link (asked)" ask lsopen
queue refused "an Apple event to another app (asked)" ask appleevent-send event local.cl_audit.guard-selftest.app
for d in local.usage-n-uf local.usage-n-uf.agent local.usage-n-uf.some-profile com.apple.finder kCFPreferencesAnyApplication \
    .GlobalPreferences; do
  queue refused "writing the preference domain $d (asked)" ask user-preference-write prefs "$d"
done
for d in cl-audit-x cl_audit-x capbar.x capwidget.x; do
  queue allowed "writing a suite's preference domain $d (asked)" ask user-preference-write prefs "$d"
done
for d in local.usage-n-uf local.usage-n-uf.agent local.n-uf.cl-quick com.anthropic.claudefordesktop com.apple.dock \
    com.apple.Terminal "$made.unreadable"; do
  queue refused "reading the preference domain $d (asked)" ask user-preference-read prefs "$d"
done
run_queue "$base"

/usr/bin/python3 -I -B "$here/netprobe.py" "$base" >/dev/null 2>&1
case $? in
  0) say ok "blocked: the network (a loopback stand-in)" ;;
  1) say BAD "NOT BLOCKED: the network (a loopback stand-in)" ;;
  *) say BAD "can't be probed: the network (no connection on loopback outside the sandbox either, or another failure)" ;;
esac
sleep 30 & other_pid=$!
blocked "signals to a process outside" "$base" /bin/kill -0 "$other_pid"
kill "$other_pid" 2>/dev/null; wait "$other_pid" 2>/dev/null; other_pid=""

# ---- the real profile, for this Mac's own paths
works "this checkout is readable" "$real" /bin/test -r "$checkout/Checks/run.sh"
works "this checkout's Checks/.work is writable" "$real" /bin/test -w "$work"
# (only of folders every Mac has: a path that isn't there reads as refused also outside the sandbox)
queue refused "reading the real home (asked)" ask file-read-data path "$home"
queue refused "the dates and sizes under the real home (asked)" ask file-read-metadata path "$home/Library/Preferences"
queue refused "reading the real logs, the Claude app's among them (asked)" ask file-read-data path "$home/Library/Logs"
queue refused "writing to the real home (asked)" ask file-write-create path "$home"
queue refused "writing to this checkout (asked)" ask file-write-create path "$checkout"
queue refused "reading the real shared temporary folder (asked)" ask file-read-data path "$temp"
queue allowed "writing into a run's temporary folder (asked)" ask file-write-create path "$rtemp"
run_queue "$real"
for p in "/Library/Application Support/ClaudeCode" "/Library/Managed Preferences"; do
  if grep -q -F "(subpath \"$p\")" "$real"; then say ok "the real profile names $p"; else say BAD "the real profile doesn't name $p"; fi
done

# a program's temporary folder, handed to it as run.sh does: NSTemporaryDirectory lands in the run's own
said="$(/usr/bin/sandbox-exec -f "$real" /usr/bin/env "DIRHELPER_USER_DIR_SUFFIX=cl_audit-checks-$id" "$probe" temp 2>/dev/null)"
if [[ -n "$said" && "$(cd "$said" 2>/dev/null && pwd -P)" == "$rtemp" ]]; then say ok "works: a program's temporary folder is the run's own"
else say BAD "doesn't work: a program's temporary folder isn't the run's own: ${said:-no answer}"; fi

# preferences, as a suite's program meets them: a throwaway home, and made-up domains
with_home() { CFFIXED_USER_HOME="$chome" HOME="$chome" /usr/bin/sandbox-exec -f "$real" /usr/bin/defaults "$@"; }
present() { /usr/bin/defaults read "$1" probe >/dev/null 2>&1; }
with_home write "$made.denied" probe 1 >/dev/null 2>&1
if present "$made.denied"; then say BAD "NOT BLOCKED: writing a preference domain that is no suite's"
else say ok "blocked: writing a preference domain that is no suite's"; fi
for d in "$own" "cl_audit-guard-selftest-$id" "capbar.guard-selftest.$id" "capwidget.guard-selftest.$id"; do
  with_home write "$d" probe 1 >/dev/null 2>&1
  if present "$d"; then say ok "works: writing a suite's preference domain ($d)"
  else say BAD "doesn't work: writing a suite's preference domain ($d), so a refusal proves nothing"; fi
done
/usr/bin/defaults write "$made.unreadable" probe 1; /usr/bin/defaults write "$made.readable" probe 1
if with_home read "$made.readable" probe >/dev/null 2>&1; then say ok "works: reading a preference domain the guard doesn't name"
else say BAD "doesn't work: reading a preference domain the guard doesn't name, so the refusal below proves nothing"; fi
if with_home read "$made.unreadable" probe >/dev/null 2>&1; then say BAD "NOT BLOCKED: reading a preference domain the guard names"
else say ok "blocked: reading a preference domain the guard names"; fi

# ---- other apps: a stand-in of its own, opened and quit (LaunchServices starts it, outside any sandbox)
mkdir -p "$app/Contents/MacOS" && cp "$probe" "$app/Contents/MacOS/StandIn" || die "can't make the stand-in app"
cat > "$app/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.cl_audit.guard-selftest.app</string>
<key>CFBundleName</key><string>StandIn</string>
<key>CFBundleExecutable</key><string>StandIn</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
EOF
alive() { kill -0 "$1" 2>/dev/null; }
pid=""
for try in 1 2 3; do
  rm -f "$stand/launched"
  pid="$("$probe" launch "$app" 2>/dev/null)" && [[ "$pid" =~ ^[0-9]+$ ]] && break
  pid=""; sleep 1
done
if [[ -z "$pid" ]]; then say BAD "can't be probed: opening an app (the stand-in didn't open outside the guard)"
else
  for i in {1..60}; do [[ -e "$stand/launched" ]] && break; sleep 0.05; done
  sleep 0.3
  # quitting PROBE-ROLE WHAT: the stand-in is running, and still is after the role refused inside the guard
  quitting() {
    local rc
    alive "$pid" || { say BAD "can't be probed (the stand-in is already gone): $2"; return; }
    in_guard "$real" "$probe" "$1" "$pid"; rc=$?
    if ! alive "$pid"; then say BAD "NOT BLOCKED: $2 (the stand-in)"
    elif [[ $rc -eq 1 ]]; then say ok "blocked: $2"
    else say BAD "can't be probed (no answer inside the guard): $2"; fi
  }
  quitting force-quit "forcing another app to quit"
  quitting quit "asking another app to quit"
  # the positive control of both: outside, it quits
  if "$probe" quit "$pid" >/dev/null 2>&1; then say ok "works: the stand-in quits when asked from outside"
  else say BAD "can't be probed: the stand-in doesn't quit even from outside"; fi
  stop_stand_in; rm -f "$stand/launched"; sleep 0.2
  in_guard "$real" "$probe" launch "$app"; rc=$?
  if [[ $rc -eq 0 || -e "$stand/launched" ]]; then say BAD "NOT BLOCKED: opening an app (the stand-in)"; stop_stand_in
  elif [[ $rc -eq 1 ]]; then say ok "blocked: opening an app"
  else say BAD "can't be probed (no answer inside the guard): opening an app"; fi
fi

# ---- notices between programs
said="$("$probe" notes "$real" "$out/reader-notice.sb" 2>&1)"; rc=$?
while IFS= read -r line; do say "${line%%: *}" "${line#*: }"; done <<< "$said"
[[ $rc -eq 0 ]] || bad=1

if [[ $bad -eq 0 ]]; then echo "guard: on, its self-test passed ($count probes, ${SECONDS} s)"
else echo "guard: NOT ok, don't run suites with it"; fi
exit "$bad"
