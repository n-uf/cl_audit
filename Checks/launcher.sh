#!/usr/bin/env bash
# The agent launcher's checks (Launcher/main.c): it is the pinned source, two builds of it are the same file, and in a made-up app
# it starts that app's own agent and nothing else. The agent here is a stand-in that prints how it was started; no app is opened,
# nothing is registered with launchd, and nothing outside Checks/.work/launcher is written. A shell script with one tiny compile, so
# it isn't in the sandbox.
#   Checks/launcher.sh
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
repo="$(cd "$here/.." && pwd -P)"
work="$here/.work/launcher"
fails=0
check() { if [ "$1" = 0 ]; then echo "ok: $2"; else echo "FAIL: $2"; fails=$((fails + 1)); fi; }
rm -rf "$work"; mkdir -p "$work" || exit 1

"$repo/scripts/launcher-pin.sh" --source; check $? "the source is the pinned one"

# built and signed as build.sh does, twice, in two folders
make() {
  mkdir -p "$(dirname "$1")"
  xcrun clang -O2 -arch arm64 -mmacosx-version-min=13.0 -o "$1" "$repo/Launcher/main.c" \
    && codesign --force --sign - --identifier local.usage-n-uf-agent-launcher "$1" 2>/dev/null
}
app="$work/cl_audit.app"; launcher="$app/Contents/Helpers/cl_audit-agent"
make "$launcher" && make "$work/again/cl_audit-agent"; check $? "it compiles and signs"
cmp -s "$launcher" "$work/again/cl_audit-agent"; check $? "two builds of it are the same file, byte for byte"
"$repo/scripts/launcher-pin.sh" "$launcher"; check $? "the built one: the pinned file, or made with another Xcode"

# what isn't validly signed fails the pin on its own, whichever Xcode made it
refused() {   # refused FILE WHY WHAT
  local out st; out="$("$repo/scripts/launcher-pin.sh" "$1" 2>&1)"; st=$?
  [ "$st" = 1 ] && grep -q "^FAIL launcher: $2" <<< "$out"; check $? "$3: refused (exit $st)"
}
bad="$work/bad"; mkdir -p "$bad/bin"
cp "$launcher" "$bad/unsigned" && codesign --remove-signature "$bad/unsigned"; refused "$bad/unsigned" "no valid signature" "one with no signature"
cp "$launcher" "$bad/changed" && printf 'X' | dd of="$bad/changed" bs=1 seek=4096 conv=notrunc 2>/dev/null
refused "$bad/changed" "no valid signature" "one changed after it was signed"
head -c 2000 "$launcher" > "$bad/cut"; refused "$bad/cut" "no valid signature" "one cut short"
# (a stand-in codesign, for certificates this Mac needn't have)
printf '#!/bin/sh\n[ "$1" = --verify ] || echo "Authority=$SIGNER"\n' > "$bad/bin/codesign"; chmod +x "$bad/bin/codesign"
PATH="$bad/bin:$PATH" SIGNER="Apple Development: Somebody" refused "$launcher" "signed neither" "one signed with another certificate"
PATH="$bad/bin:$PATH" SIGNER="Developer ID Application: Somebody" "$repo/scripts/launcher-pin.sh" "$bad/unsigned" > "$bad/out" 2>&1 && grep -q "not compared" "$bad/out"
check $? "one signed with a Developer ID: known by its team, its bytes not compared"
out="$(PATH="$bad/bin:$PATH" SIGNER="Developer ID Application: Somebody" "$repo/scripts/launcher-pin.sh" --release "$bad/unsigned" 2>&1)"; st=$?
[ "$st" = 0 ] && grep -q "not compared" <<< "$out"
check $? "--release accepts a Developer ID signature without byte comparison (exit $st)"
# (a stand-in vtool that reports a different SDK/linker than Launcher/PIN)
mkdir -p "$bad/mismatch-bin"
printf '#!/bin/sh\nprintf "sdk 0.0\\nversion 0.0\\n"\n' > "$bad/mismatch-bin/vtool"; chmod +x "$bad/mismatch-bin/vtool"
out="$(PATH="$bad/mismatch-bin:$PATH" "$repo/scripts/launcher-pin.sh" --release "$launcher" 2>&1)"; st=$?
[ "$st" = 1 ] && grep -q '^FAIL launcher: release requires the pinned launcher' <<< "$out"
check $? "--release refuses an ad hoc launcher from another SDK/linker (exit $st)"
out="$(PATH="$bad/mismatch-bin:$PATH" "$repo/scripts/launcher-pin.sh" "$launcher" 2>&1)"; st=$?
[ "$st" = 0 ] && grep -q 'launcher: NOTE:' <<< "$out"
check $? "without --release an ad hoc launcher from another SDK/linker stays exit 0 with NOTE (exit $st)"

# the made-up app's agent, at the one path the launcher may start
agent="$app/Contents/Library/LoginItems/cl_audit Agent.app/Contents/MacOS/UsageDock"
stand_in() {   # stand_in FILE WORD
  mkdir -p "$(dirname "$1")"
  printf '#include <stdio.h>\nint main(int c, char **v) { printf("%s %%s", v[0]); for (int i = 1; i < c; i++) printf(" [%%s]", v[i]); puts(""); return 7; }\n' "$2" > "$work/stand-in.c"
  xcrun clang -arch arm64 -o "$1" "$work/stand-in.c"
}
stand_in "$agent" agent || check 1 "the stand-in agent compiles"
out="$("$launcher" one "two words")"; st=$?
[ "$st" = 7 ] && [ "$out" = "agent $agent [one] [two words]" ]
check $? "it becomes the app's own agent, at its exact path, with the arguments as given (exit $st)"

# started from another folder, through a link and through a path with .. in it: still the app the launcher lies in
stand_in "$work/decoy/Library/LoginItems/cl_audit Agent.app/Contents/MacOS/UsageDock" decoy
mkdir -p "$work/decoy/Helpers"; ln -s "$launcher" "$work/decoy/Helpers/cl_audit-agent"
out="$(cd / && "$work/decoy/Helpers/cl_audit-agent")"; [ "$out" = "agent $agent" ]
check $? "through a link in another app's folder: the agent of the app it really lies in, not that folder's"
mkdir -p "$app/Contents/MacOS"
out="$(cd "$work/decoy" && "../cl_audit.app/Contents/MacOS/../Helpers/cl_audit-agent")"; [ "$out" = "agent $agent" ]
check $? "through a relative path with .. in it: the same agent"
out="$(cd "$work/decoy" && PATH="$work/decoy:$PATH" HOME="$work/decoy" DYLD_LIBRARY_PATH="$work/decoy" "$launcher")"; [ "$out" = "agent $agent" ]
check $? "the current folder, PATH and HOME don't choose what it starts"

# no agent: EX_CONFIG, so launchd (KeepAlive, SuccessfulExit false) tries again later; nothing else is started in its place
mv "$agent" "$agent.away"
out="$("$launcher" 2>/dev/null)"; st=$?
[ "$st" = 78 ] && [ -z "$out" ]; check $? "no agent there: it ends with 78 and starts nothing (exit $st)"

rm -rf "$work"
[ "$fails" = 0 ] && echo "launcher checks: all passed" || echo "launcher checks: $fails failed"
exit $((fails > 0))
