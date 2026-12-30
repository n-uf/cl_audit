#!/usr/bin/env bash
# The one entry point for cl_audit's check suites.
#
#   Checks/run.sh [kit|reader|signin|backup|surfaces|docktile|accounts|firstrun|retention|setup|window|move|resume|sidefiles|claudestatus|limithistory|capacity|statsfacts|contract|exchange|register|removal|profiles|updates|doctor|storage|storagecas|toolprofiles|auditipc|auditstore|dockbatcher|iconhostintegrity|toolcollector|render|scan|gallery|uiguard|launcher|audit_ui|all] [--volume] [--no-build] [--clean]
#
#   --clean   remove the built modules first (Checks/.work/kit-modules, and the app's sources as a module in Checks/.work/app-modules),
#             so every one is compiled again (they're kept between runs otherwise, each skipped while its content stamp matches:
#             scripts/modules.sh)
#
#   kit       the shared modules' own suites (ProfileCore, Runs, ClaudeAuth, ClaudeSignIn, AddressPrivacy: how a hidden address is
#             drawn, spoken and put in a sentence, and MenuRows): the vendored cl_kit tag's Checks/run.sh, on Vendor/cl_kit-<tag>/
#             itself (Vendor/CL_KIT names the tag; CL_KIT_LOCAL's own suites, written in that checkout, while it is set)
#   reader    what cl_audit took back from cl_kit (26.11.10): the reader as a state machine, the status record, its codec and the
#             small picture, the usage replies, the account book and the tidy standby lists, finding accounts on this Mac and
#             the Keychain item read with a fake `security`
#   signin    the model, rules and page logic checks (the sign-in watch, New profile, the switch's move, menus, Restore/Export/Import pages)
#   surfaces  the one account answer (AccountResolver) and every screen reading it alike; the Claude app's account from its log;
#             no screen reading the sign-in files itself
#   docktile  the Dock tile plug-in (DockTile/) in a sandbox that kills it on a sign-in, Keychain, program, network or standby
#             read: every entry point, broken and absurd records, a broken profile list, no bundle, an update (it leaves). The notices it
#             posts and hears have names of this run's own (CL_AUDIT_NOTICE_PREFIX=test.<pid>.), so no running cl_audit hears them. A click on
#             a Dock icon as the agent answers it: what opens comes in the place of the icon's app (stand-ins; nothing is opened). Then what
#             the plug-in and the Dock icon apps' own program (IconHost/) hold, read from builds of the two (scripts/isolation.sh)
#   accounts  the one-folder model: an older profiles file's kept folders as leftovers (offered to the Trash, their Keychain item named,
#             never touched), the folder's account followed by itself, the account book, the switch's watch, the sign-in script,
#             Add account, the menus' lines, the old standby files cleaned, old switches read only
#   backup    the Sessions backup, restore, export and import checks (hostile zips, an encrypted image, a second volume)
#   firstrun  the first-run page and the Claude lookup
#   retention which transcripts Claude Code's clean-up deletes (window sessions, release markers, managed settings), Restore/Import's Would be deleted
#   setup     Claude Code's setup (CLAUDE.md, skills, agents, commands, settings.json with its scripts, the plugin list) in Export, Import, Backup
#             and Restore: the scan, links, hostile files, never over what is here, Undo, the pages' rows
#   window    the Claude window's MCP settings (claude_desktop_config.json) and scheduled tasks (paused on import, with their prompts and
#             sessions) in Export, Import, Backup and Restore; hostile images; format version 3
#   move      a move to another Mac (format 4): cl_audit's own profiles and settings, the move export (real ids, an encrypted image only),
#             an import into a second, fresh throwaway home (Checks/.work/move/b/home), Undo; hostile profiles files and images
#   resume    a moved session resumes in the right folder (format 5): the sessions whose folder isn't here, Pick re-points the transcript,
#             its lines' cwd and the Code-tab entry, Undo, the long-name hash, the code checklist from fake git repos (credentials out,
#             in the image only), memory on in a move; a second fresh home (Checks/.work/resume/b/home), projects in Checks/.work/resume/code
#   sidefiles a moved session's side files (format 6): task lists, plans, prompt history with pasted text, a folder's trust in .claude.json
#             (spliced byte for byte), Rewind's backups and paths; the key scan, caps, Undo, a session picked later, hostile side.json and
#             images; a second fresh home (Checks/.work/sidefiles/b/home), projects in Checks/.work/sidefiles/code
#   claudestatus Claude's own service status (Sources/ClaudeStatus.swift, ClaudeStatusPoller.swift) on fixture JSON, no network: all
#             operational, a degraded component, a major outage with an incident, a renamed component (unknown), malformed JSON, a
#             failed fetch keeping the last state, staleness, the poll's timing and backoff, the record's field, the failure reason
#   limithistory  "what used my limit" (Sources/LimitHistory.swift): the percent snapshots per profile (rotation to two weeks, the
#             quiet-stretch record, owner-only files with no address or token), the join of a window's percent change with the
#             replies in it (likely drivers by token share), the pace line, and the spike alert through the reader (once per
#             spike; none at the first read, for stale numbers or with alerts off)
#   capacity  "Capacity across accounts" (Sources/Capacity*.swift) on made-up profiles, records and histories: the plan's usage tier
#             (20x, 5x, a team seat's own, unknown), a shared account counted once, the totals and the full count, the pace
#             (none from too little history), the timeline (a full account's reset brings back 0, a cancelled end, several weekly
#             resets, short or covered), the renewal estimate (the 31st into a short month, a typed date, no billing, a team
#             seat), this month's spend, the prefs' bytes, and the record's new fields; no file of the Mac is read
#   statsfacts the stats card's numbers (Sources/StatsFactsCompute.swift) on fixture replies: streaks across a gap and today still empty,
#             daylight-saving days (23 and 25 hours, a zone with no midnight), the peak hour in local time and its ties, the favourite
#             model and its ties, sessions and messages, the 7 d / 30 d / all periods, the 26-week heatmap's shape, an empty history,
#             the scanner's session id field, 100,000 replies; no session file of the Mac is read
#   contract  the usage contract's language-neutral cases (Contract/cases/*.json, Contract/README.md) through the app's own functions: the
#             usage endpoint's parsing, the profile reply's plan facts, seats and the one owner rule, the reader's backoff and its
#             held readings, the stale / full / pace verdicts, the status file's decoding, Claude's status feed; every case's source
#             line must exist, and no file of the Mac is read
#   exchange  the readings shared with other programs of this user (Sources/SharedReadings.swift): what a record holds and never holds, its
#             file's modes, a peer's newer reading shown with its own time and never one's own, a busy provider left alone by the
#             schedule and Refresh now, the reader with a peer beside it; the Codex and Antigravity tool profiles (Sources/ToolService.swift)
#             on made-up homes
#   register  the subscription register (Sources/SubscriptionRegister.swift): the billing settings taken over with nothing lost or made up,
#             twice the same, edits and an older app's edits, a stop half way, conflicts for review, the library's resolver
#   removal   Uninstall's moves to the Trash (a stand-in folder) with an outcome each and another try, a chosen backups folder, the
#             5 s wait before anything is asked and Put Back in it, what either answer does. `Uninstall.run` itself never runs
#   profiles  a profile turned off (Sources/ActiveProfiles.swift): an older profiles file, off and on again with nothing lost, nothing of it
#             taken for a removed profile's, no read, Keychain ask, request, record, shared reading or alert for it, no place on any screen,
#             which profile stands in for it over every mix, and its Settings page with no control moving. Every tool it could reach is a stand-in
#   updates   the word on a newer cl_audit (Sources/Updates.swift) with a stand-in for GitHub and a clock of its own: which release is newer,
#             asked once a day, off (no request, nothing shown), the page a click opens, let go of, and nothing asked or written once an
#             uninstall began. No request is made
#   doctor    Diagnostics (Sources/Doctor.swift) on a made-up Mac: every finding in good order and in each bad one, that a look changes
#             nothing on the disk, and that no address, id, key, path or name leaves with the copied text or the JSON
#   storage   what the data folder takes on the disk (Sources/StorageMeasure.swift, `--measure-storage`), on made-up folders of real APFS
#             clones: shared blocks against those a write made one clone's own, each category (compact storage and the originals set aside
#             too), hard links once, nothing written, nobody named. It compiles that one file and the suite only, so it takes seconds
#   storagecas  backups kept by their contents (Sources/BackupCAS.swift: random folders there and back, a writer beside a backup, one bit
#             wrong anywhere, the first format taken over and its originals' two starts, sweeps in any order), which may go
#             (Sources/BackupRetention.swift), the billing journal put away by month (Sources/JournalRotation.swift) and the page's
#             words and pictures (Checks/.work/storagecas/out). It prints its seed; none of the app's other sources is compiled
#   toolprofiles  the non-Claude tool profiles sidecar store (Sources/ToolProfiles.swift), provider capabilities
#             (Sources/ProviderCapabilities.swift) and Settings' writes to it (Sources/ToolCatalog.swift): Foundation + Darwin
#             only, no app or kit compile, so it takes seconds
#   auditipc  the agent lease and UNIX-domain IPC server/client (Sources/AuditIPC.swift): Swift 6, Foundation + Darwin only
#   auditstore  the accounts JSON store, three-way merge and lock discipline (Sources/AuditStore.swift): Swift 6, Foundation + Darwin only
#   dockbatcher  the Dock batch planner, vanish quarantine and locked reconciler (Sources/DockBatcher.swift): Swift 6, Foundation + Darwin only
#   iconhostintegrity  the Dock icon host bundle fingerprint, canonical plist digest and atomic bundle swap
#             (Sources/IconHostIntegrity.swift): Swift 6, Foundation + Darwin + CryptoKit only
#   toolcollector  non-Claude tool collection gating, scheduling, migration, alerts and Terminal launch
#             (Sources/ToolCollector.swift, Sources/ToolProfiles.swift, Sources/ProviderCapabilities.swift): Swift 6, Foundation + Darwin only
#   render  pictures of the pages (switch, backups, restore, export, import, setup row, first run) into Checks/.work/render
#   scan      the app's own SecretScan over every file in Checks/ (zero hits expected), then tools/leakscan.py: real addresses, ids and
#             paths, and the personal and business words of a list kept out of the repository (LEAKWORDS=<file>, or Checks/.work/leakwords:
#             one a line; with none the word check is skipped, and it says so)
#   gallery   the look library's own pictures (Gallery/main.swift of the vendored cl_ui tag, or of CL_UI_LOCAL's worktree): every
#             main control of cl_ui in Std, Black and Silver, into Checks/.work/gallery/out. It builds only cl_ui (Checks/.work/gallery/
#             modules, the same stamped recipe) and the gallery program, no kit module and no app source, so it takes seconds.
#             Not part of `all`: ask for it by name (cl_ui's own scripts/gallery.sh draws the same, in its own repository)
#   uiguard  the UI guard (scripts/ui-guard.sh): any view type or SwiftUI import in Sources/ or Agent/ fails the build; the module's import
#             lint; no compile
#   launcher  the agent's launcher (Launcher/main.c): the pinned source, the same file from two builds (its SHA-256 printed, and compared
#             with Launcher/PIN), and that it starts the agent of the app it lies in and nothing else, on a stand-in agent
#   audit_ui  the screens module (Modules/audit_ui/) on its own: its sources and Checks/audit_ui/main.swift only, none of the app's
#   all       kit, reader, signin, backup, surfaces, docktile, accounts, firstrun, retention, setup, window, move, resume, sidefiles, claudestatus, limithistory, capacity, statsfacts, contract, exchange, register, removal, profiles, updates, doctor, storage, storagecas, toolprofiles, auditipc, auditstore, dockbatcher, iconhostintegrity, toolcollector, render, scan, uiguard, launcher, audit_ui
#
#   --volume    backup: mount a small HFS+ disk image and run the cross-volume checks on it (it is unmounted again)
#   --no-build  run the binaries built by the last run
#   APP=<worktree>  check another tree than the one this file is in
#
#   CL_KIT_LOCAL=<a cl_kit checkout>, CL_UI_LOCAL=<a cl_ui checkout>, AGENT_USAGE_LOCAL=<a folder with a built agent-usage>
#                         build against those instead of the vendored tags, and say so (scripts/modules.sh, scripts/agent-usage.sh)
#
#   CL_AUDIT_DISTURB=1    surfaces may run now. It reaches the person at the Mac (it shows a real window), so without it a run that
#                         names it is refused, and `all` (or no suite named) skips it and says so
#   CL_AUDIT_UNGUARDED=1  no sandbox (below): the suites' programs run with the account's full access, and the run says so
#
# The guard (Checks/guard/): every suite's program runs in a sandbox (sandbox-exec) that keeps it from the whole home (but
# this checkout) and the other real data, the Keychain, other apps and programs, the network, preference domains that aren't a
# suite's and every write outside this checkout's Checks/.work, build/ and a temporary folder of the run's own. It is made
# and tested once per run (a few seconds); if that fails, nothing runs. What a part gets beyond it is in
# Checks/guard/exceptions.sh. The compiles are outside it.
#
# Every compile goes through the shared build lock. The suites are heavy: wrap the whole call in a heavy-work queue if your
# machine has one. Never wrap run.sh itself in an outer lockf: its compiles take the lock themselves, so the outer one would hold it
# and every compile would wait on it for ever.
#
# Safety: each suite runs with HOME and CFFIXED_USER_HOME at Checks/.work/<suite>/home, a throwaway folder it empties and
# fills with sample accounts and sessions. Nothing here opens the app, the Dock or Terminal, and nothing reads the real
# data. A suite (and this script) refuses to run when its home is anywhere else. Outside Checks/.work it only touches the
# preference files its own run made (clean_prefs below removes them).
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
APP="${APP:-$REPO}"
WORK="$HERE/.work"
LOCK=/private/tmp/cl_audit-build.lock

disturb=0; [[ "${CL_AUDIT_DISTURB:-}" != 1 ]] || disturb=1
unguarded=0; [[ "${CL_AUDIT_UNGUARDED:-}" != 1 ]] || unguarded=1
# the suites that reach the person at the Mac: why (and failing for every other suite)
disturbs() {
  case "$1" in
    surfaces) echo "it shows a real cl_audit window on this screen" ;;
    *) return 1 ;;
  esac
}

suites=(); volume=0; build=1; clean=0
for a in "$@"; do
  case "$a" in
    --clean) clean=1 ;;
    kit|reader|signin|backup|surfaces|docktile|accounts|firstrun|retention|setup|window|move|resume|sidefiles|claudestatus|limithistory|capacity|statsfacts|contract|exchange|register|removal|profiles|updates|doctor|storage|storagecas|toolprofiles|auditipc|auditstore|dockbatcher|iconhostintegrity|toolcollector|render|scan|gallery|uiguard|launcher|audit_ui)
      if [[ $disturb -eq 0 ]] && why="$(disturbs "$a")"; then
        echo "refusing $a: $why. Set CL_AUDIT_DISTURB=1 when it may run now." >&2; exit 64
      fi
      suites+=("$a") ;;
    all) suites+=(kit reader signin backup surfaces docktile accounts firstrun retention setup window move resume sidefiles claudestatus limithistory capacity statsfacts contract exchange register removal profiles updates doctor storage storagecas toolprofiles auditipc auditstore dockbatcher iconhostintegrity toolcollector render scan uiguard launcher audit_ui) ;;
    --volume) volume=1 ;;
    --no-build) build=0 ;;
    -h|--help) sed -n '2,/^set -/p' "$0" | sed '$d'; exit 0 ;;
    *) echo "unknown argument: $a" >&2; exit 64 ;;
  esac
done
[[ ${#suites[@]} -gt 0 ]] || suites=(kit reader signin backup surfaces docktile accounts firstrun retention setup window move claudestatus render scan uiguard audit_ui)

# two places a checkout can be that turn checks red for no fault of the code's
physical="$(cd "$REPO" && pwd -P)"
case "$physical/" in
  /private/tmp/*|/tmp/*) echo "WARNING: this checkout is under /tmp (a link to /private/tmp): move, resume and sidefiles go red here. Use a checkout elsewhere." ;;
esac
uuid_path='[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
[[ ! "$physical" =~ $uuid_path ]] || echo "WARNING: this checkout's path holds a UUID, which accounts takes for a session ID: it goes red here. Use a checkout elsewhere."

# hdiutil for a check's own images: a busy moment is waited for, and what a stopped program left attached is let go of
. "$HERE/support/images.sh"

# What a run takes back, also when it is interrupted (Ctrl-C, TERM): the preference domains and the disk images of the program
# that was running, the backup suite's own image, the programs' temporary folder and a copy of a word list
running_bin=""; running_pidfile=""; mounted=""; suite_temp=""; words_copy=""
at_exit() {
  local status=$?
  trap - EXIT; trap '' INT TERM HUP     # (a second Ctrl-C doesn't cut the cleaning short)
  [[ -z "$running_bin" ]] || images_let_go "$(dirname "$running_bin")" "${suite_temp:-/nonexistent}" || true
  [[ -z "$running_bin" ]] || clean_prefs "$running_bin" "$(cat "$running_pidfile" 2>/dev/null)"
  [[ -z "$mounted" ]] || WORK_BACKUP="$mounted" bash "$HERE/backup/vol.sh" down >/dev/null 2>&1 || true
  [[ -z "$suite_temp" ]] || rm -rf "${suite_temp:?}"
  [[ -z "$words_copy" ]] || rm -f -- "${words_copy:?}"
  exit $status
}
trap at_exit EXIT
trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP

# The guard: its profiles made and proven once for the whole run, before anything is compiled or started
GUARD="$WORK/guard/profiles"
if [[ $unguarded -eq 1 ]]; then
  echo "!!! THE GUARD IS OFF (CL_AUDIT_UNGUARDED=1): the suites' programs run with this account's full access. !!!"
else
  . "$HERE/guard/exceptions.sh" || exit 1
  if said="$("$HERE/guard/make-guard.sh" "$GUARD" "$APP" 2>&1)"; then
    tail -n 1 <<< "$said"
  else
    printf '%s\n' "$said"
    echo "the guard can't be made or its self-test failed: nothing runs. (To run without it, on purpose: CL_AUDIT_UNGUARDED=1.)" >&2
    exit 1
  fi
  # the programs' own temporary folder: the guard closes the account's shared one, where the live app writes
  temp="$(cd "$(/usr/bin/getconf DARWIN_USER_TEMP_DIR)" && pwd -P)" || exit 1
  suite_temp="$temp/cl_audit-checks-$$"
  mkdir -p "$suite_temp" && chmod 700 "$suite_temp" || exit 1
fi
# guard_for PART: sets `guard` to what that part's program is started with (nothing: it runs unguarded, and why is said)
guard_for() {
  guard=()
  [[ $unguarded -eq 0 ]] || return 0
  local why profile="$GUARD/base.sb"
  if why="$(guard_outside_reason "$1")"; then echo "guard: $1 runs OUTSIDE it: $why"; return 0; fi
  # (by the list of exceptions, never by what files happen to be there)
  case " $guard_exception_parts " in
    *" $1 "*) profile="$GUARD/$1.sb"; echo "guard: $1 has an exception (Checks/guard/exceptions.sh)" ;;
  esac
  [[ -f "$profile" ]] || { echo "no guard profile at $profile: nothing runs" >&2; exit 1; }
  # …and inside it, a system PATH (a folder of the caller's may be one the program can't read) and the run's temporary folder
  guard=(/usr/bin/sandbox-exec -f "$profile" /usr/bin/env PATH=/usr/bin:/bin:/usr/sbin:/sbin
         "DIRHELPER_USER_DIR_SUFFIX=cl_audit-checks-$$" "TMPDIR=$suite_temp/")
}

# the app's sources without its own main.swift, plus the widget views and the Dock tile plug-in's sources the app compiles in: what the
# app suites check, compiled once for all of them (build_app_lib below)
srcs=()
for f in "$APP"/Sources/*.swift; do [[ "$(basename "$f")" == main.swift ]] || srcs+=("$f"); done
srcs+=("$APP/Widget/WidgetViews.swift" "$APP/Widget/CapacityWidgetFeed.swift" "$APP"/DockTile/*.swift)
frameworks=(-framework AppKit -framework SwiftUI -framework Charts -framework Security -framework ServiceManagement
            -framework UserNotifications -framework WidgetKit)

# The shared modules from the vendored cl_kit and cl_ui tags, or CL_KIT_LOCAL's and CL_UI_LOCAL's checkouts (scripts/modules.sh), built
# once per run like build.sh does, but with testing on, into one folder every app suite links
repo="$APP"
. "$APP/scripts/modules.sh" || exit 1
. "$APP/scripts/dock-programs.sh"
. "$APP/scripts/isolation.sh"
# the agent-usage library the app's usage logic runs in (Vendor/AGENT_USAGE): fetched when missing, sha256 checked, then linked into every
# program that holds the app's sources (compile() below). AGENT_USAGE_LOCAL=<dir>: that build instead, said loudly (scripts/agent-usage.sh)
"$APP/scripts/vendor.sh" --check usage >&2 || exit 1
. "$APP/scripts/agent-usage.sh" || exit 1
MODS="$WORK/kit-modules"
# what the app's sources link: every kit module and agent-usage's library, each before the ones it needs (scripts/modules.sh, app_link)
app_lib=(); while IFS= read -r f; do app_lib+=("$f"); done < <(app_link "$MODS" "$usage_lib")
# and what the screens module alone needs
screens_lib=(); while IFS= read -r f; do screens_lib+=("$f"); done < <(menurows_link "$MODS"; privacy_link "$MODS")
screens_lib+=(-lProfileCore)
# The modules are kept between runs: each is skipped while its content stamp matches (scripts/modules.sh), so a run builds
# only what changed. cl_ui (the vendored tag, or CL_UI_LOCAL's worktree) is built at -Onone -enable-testing and, as it is the
# look only, with no -D flag of an app's; cl_audit's own modules (Modules/<name>/) at -Onone -enable-testing with the suites'
# -D flags: so a suite can reach their internals with @testable import.
build_kit() {
  local m kit_modules=(ProfileCore SafeFS Runs ClaudeAuth ClaudeHooks SafeNet AppLifecycle AgentUsageExchange AgentUsageDirect AddressPrivacy MenuRows CLUITokens CLUI cl_ui)
  if [[ $build -eq 0 ]]; then
    for m in "${kit_modules[@]}"; do [[ -f "$MODS/lib$m.a" ]] || { echo "no $m at $MODS (run without --no-build)" >&2; return 1; }; done
    return 0
  fi
  local t0 st=0; t0="$(date +%s)"
  if [[ $clean -eq 1 ]]; then echo "removing the built modules ($MODS, $APP_MODS)…"; /usr/bin/lockf -k "$LOCK" rm -rf "$MODS" "$APP_MODS"; fi
  /usr/bin/lockf -k "$LOCK" bash -c 'repo="$1"; . "$1/scripts/modules.sh" || exit 1
    build_modules "$2" -Onone -enable-testing || exit 1
    build_direct "$2" -Onone -enable-testing || exit 1
    build_privacy "$2" -Onone -enable-testing || exit 1
    build_menurows "$2" -Onone -enable-testing || exit 1
    build_ui "$2" -Onone -enable-testing || exit 1
    build_local_modules "$2" -Onone -enable-testing -D STAGE3 -D CL_AUDIT_CHECKS -D CL_AUDIT_TESTING' _ "$APP" "$MODS" 2>&1 \
    | grep -E "error|skipped|compiling|lint|imports|not in module_order|no rules|LOCAL" || true
  # (a recipe that failed leaves no stamp, whatever library an earlier run left)
  for m in kit direct privacy menurows cl_ui $(local_modules); do [[ -f "$MODS/$m.stamp" ]] || { echo "compile failed: the modules of $m" >&2; st=1; }; done
  for m in "${kit_modules[@]}" $(local_modules); do [[ -f "$MODS/lib$m.a" ]] || { echo "compile failed: $m" >&2; st=1; }; done
  echo "modules ready in $(( $(date +%s) - t0 )) s"
  return $st
}
# The app's sources as one module, UsageDockChecks, which every app suite imports (@testable) and links: compiled once, in the Swift 6
# mode as the app itself is, so what stops the app there (a main-actor closure called on another thread) stops a suite too. With the
# suites' -D flags: CL_AUDIT_CHECKS, with which Store.announce / announceStatus stop the suite unless it silences them, so no suite can
# post the real config-changed or status-changed notice, which reaches every process of the user, the operator's cl_audit and agent
# too; CL_AUDIT_TESTING, the seams only a test build has (a copy, a claim or a tool made to fail), each doing nothing until a suite sets it.
# Kept between runs like the modules, skipped while its content stamp (module_stamp, scripts/modules.sh) matches: its sources, flags and
# compiler, the stamps of the modules it imports, and the agent-usage library it is linked with.
# The whole of it, from the look at the stamp to writing it, is one turn of the build lock, so an overlapping run never takes away or
# half writes what another is compiling or linking.
APP_MODS="$WORK/app-modules"
build_app_lib() {
  [[ $build -eq 1 ]] || return 0      # (--no-build runs the suites' programs as they are)
  /usr/bin/lockf -k "$LOCK" bash -c 'set -o pipefail
    repo="$1"; mods="$2"; app_mods="$3"; usage_lib="$4"; usage_ident="$5"; shift 5      # (the rest: the sources)
    . "$repo/scripts/modules.sh" || exit 1
    flags=(-Onone -swift-version 6 -target arm64-apple-macos14.0 -parse-as-library -enable-testing -D STAGE3 -D CL_AUDIT_CHECKS -D CL_AUDIT_TESTING)
    t0="$(date +%s)"
    usage="$(shasum -a 256 < "$usage_lib")" || exit 1
    stamp="$(printf "%s\n" "$@" | module_stamp UsageDockChecks "$mods" "${flags[*]} agent-usage $usage_ident ${usage%% *}" \
      kit direct privacy menurows cl_ui $(local_modules))" || exit 1
    if module_fresh app "$app_mods" "$stamp" libUsageDockChecks.a UsageDockChecks.swiftmodule; then
      echo "UsageDockChecks (the app'\''s sources): unchanged, skipped"; exit 0
    fi
    echo "compiling UsageDockChecks (the app'\''s sources)…"
    mkdir -p "$app_mods" || exit 1
    # (all of it goes first, and again if the compile fails: no stamp, library or module of an earlier or a broken one is left)
    drop() { rm -f "$app_mods/app.stamp" "$app_mods/libUsageDockChecks.a" "$app_mods"/UsageDockChecks.{swiftmodule,swiftdoc,swiftsourceinfo,abi.json}; }
    drop
    swiftc "${flags[@]}" -module-name UsageDockChecks -emit-module -emit-module-path "$app_mods/UsageDockChecks.swiftmodule" \
      -emit-library -static -o "$app_mods/libUsageDockChecks.a" "$@" -I "$mods" > "$app_mods/build.log" 2>&1 \
      || { drop; grep -E "error" "$app_mods/build.log" >&2; echo "compile failed: UsageDockChecks (all it said: $app_mods/build.log)" >&2; exit 1; }
    printf "%s\n" "$stamp" > "$app_mods/app.stamp"
    echo "UsageDockChecks ready in $(( $(date +%s) - t0 )) s"' _ "$APP" "$MODS" "$APP_MODS" "$usage_lib" "$usage_ident" "${srcs[@]}"
}
# which of the two the named suites need (a suite not named here gets both)
needs_kit=0; needs_app_lib=0
for s in "${suites[@]}"; do
  case "$s" in
    toolprofiles|auditipc|auditstore|dockbatcher|iconhostintegrity|toolcollector) ;;
    kit|uiguard|launcher|audit_ui|gallery|storage|storagecas) needs_kit=1 ;;
    *) needs_kit=1
       # (one that will be skipped for want of CL_AUDIT_DISTURB needs nothing)
       if [[ $disturb -eq 1 ]] || ! disturbs "$s" >/dev/null; then needs_app_lib=1; fi ;;
  esac
done
# The gallery alone needs cl_ui and nothing else: its own folder, only that module built (the same stamped recipe)
if [[ ${#suites[@]} -eq 1 && "${suites[0]}" == gallery ]]; then
  MODS="$WORK/gallery/modules"
  build_gallery_modules() {
    [[ $build -eq 1 ]] || { [[ -f "$MODS/libcl_ui.a" ]] || { echo "no cl_ui at $MODS (run without --no-build)" >&2; return 1; }; return 0; }
    local t0; t0="$(date +%s)"
    if [[ $clean -eq 1 ]]; then echo "removing the built cl_ui ($MODS)…"; /usr/bin/lockf -k "$LOCK" rm -rf "$MODS"; fi
    /usr/bin/lockf -k "$LOCK" bash -c 'repo="$1"; . "$1/scripts/modules.sh" || exit 1
      echo "compiling cl_ui…"; build_ui "$2" -Onone -enable-testing' _ "$APP" "$MODS" 2>&1 \
      | grep -E "error|skipped|compiling|lint|imports|LOCAL" || true
    [[ -f "$MODS/libcl_ui.a" && -f "$MODS/cl_ui.stamp" ]] || { echo "compile failed: cl_ui" >&2; return 1; }
    echo "cl_ui ready in $(( $(date +%s) - t0 )) s"
  }
  build_gallery_modules || exit 1
elif [[ $needs_kit -eq 0 ]]; then
  :
else
  build_kit || exit 1
  [[ $needs_app_lib -eq 0 ]] || build_app_lib || exit 1
fi
local_lib=(); while IFS= read -r f; do local_lib+=("$f"); done < <(local_modules_link "$MODS")   # (before the kit's)

# compile BIN MAIN...: a suite's own files, in the Swift 5 mode, linked with UsageDockChecks; through the build lock. A failed compile
# must not leave the last binary to run
# (-force_load: the whole of the module, as when a suite compiled the sources itself. The linker would leave out a file nothing names, and
# with it a conformance only a cast asks for; and docktile looks for what the app's code holds in its own program)
compile() {
  local bin="$1" t0; shift
  [[ $build -eq 1 ]] || { [[ -x "$bin" ]] || { echo "no binary at $bin (run without --no-build)" >&2; return 1; }; return 0; }
  t0="$(date +%s)"
  rm -f "$bin"
  /usr/bin/lockf -k "$LOCK" swiftc -Onone -swift-version 5 -target arm64-apple-macos14.0 \
    -o "$bin" -D STAGE3 -D CL_AUDIT_CHECKS "$@" -I "$APP_MODS" -Xlinker -force_load -Xlinker "$APP_MODS/libUsageDockChecks.a" \
    ${local_lib[@]+"${local_lib[@]}"} "${app_lib[@]}" "${usage_link[@]}" "${frameworks[@]}" 2>&1 | grep -E "error" || true
  [[ -x "$bin" ]] || { echo "compile failed: $bin" >&2; return 1; }
  echo "${bin##*/} compiled in $(( $(date +%s) - t0 )) s"
}

# fresh_home DIR: DIR must be Checks/.work/<suite>/home (or below render/); it is emptied and made again
fresh_home() {
  case "$1" in
    "$WORK"/*/home|"$WORK"/render/*/home) ;;
    # the second homes the backup suite's child roles run in (it makes them itself; they are emptied here before a run)
    "$WORK"/backup/other/backup-test/home|"$WORK"/backup/other-tz/backup-test/home) ;;
    # the move suite's second home (the new Mac's stand-in), which its second run works in
    "$WORK"/move/b/home) ;;
    # the resume suite's second home
    "$WORK"/resume/b/home) ;;
    # the sidefiles suite's second home
    "$WORK"/sidefiles/b/home) ;;
    *) echo "refusing: $1 is not a Checks/.work/<suite>/home" >&2; exit 2 ;;
  esac
  [[ -n "$HOME" && "$1" != "$HOME" ]] || { echo "refusing: home is the real home" >&2; exit 2; }
  # (never emptied with an image still mounted in it, which a run that was killed leaves)
  images_let_go "$1" || { echo "refusing: an image is still attached in $1" >&2; exit 1; }
  # (the owner's alone whatever the umask is: the app refuses a folder the group can write to)
  rm -rf "$1"; mkdir -p "$1"; chmod 700 "$1"
}

# The checks' preference domains land in the real ~/Library/Preferences whatever CFFIXED_USER_HOME says (cfprefsd writes
# them; a domain a suite removed again leaves an empty file). After a program, only what its own run made is removed, each
# by its exact name, through cfprefsd (`defaults delete`) and then the file:
#  - <binary name>: a process's name is its preference domain, and these names belong to no other program (when none of that
#    name is alive);
#  - a name that appeared during the run and carries the program's process ID (the suites put getpid() in their domains');
#  - the few names with no process ID in them, when they appeared during the run and no check program is alive anywhere.
# Anything else that appeared is named and left. What was there before a run is never touched (but for the first kind).
PREFS="$HOME/Library/Preferences"
fixed_domains=" cl_audit-backwatch-test cl_audit-reader-switch-test capwidget.check capwidget.check2 "
check_domains() {   # the domains on disk that have a shape only a check gives one
  local f
  for f in "$PREFS"/cl-audit-*.plist "$PREFS"/cl_audit-*.plist "$PREFS"/capbar.*.plist "$PREFS"/capwidget.*.plist; do
    [[ -e "$f" ]] || continue
    f="${f##*/}"; printf '%s\n' "${f%.plist}"
  done
}
drop_domain() {   # drop_domain NAME
  /usr/bin/defaults delete "${1:?}" >/dev/null 2>&1
  rm -f -- "${PREFS:?}/${1:?}.plist"
}
pref_before=""
note_prefs() { pref_before=$'\n'"$(check_domains)"$'\n'; }
clean_prefs() {   # clean_prefs BIN [PID of the program]
  sleep 1
  local name pid="${2:-}" d alive=0 with_pid
  name="$(basename "$1")"
  pgrep -f '/Checks/\.work/[^ ]*/cl_audit-checks-' >/dev/null 2>&1 && alive=1
  with_pid="(^|[.-])${pid:-none}([.-]|\$)"
  pgrep -f "/$name( |\$)" >/dev/null 2>&1 || { [[ ! -e "$PREFS/$name.plist" ]] || drop_domain "$name"; }
  while IFS= read -r d; do
    [[ -n "$d" && "$d" != "$name" && "$pref_before" != *$'\n'"$d"$'\n'* ]] || continue
    if [[ -n "$pid" && "$d" =~ $with_pid ]]; then drop_domain "$d"
    elif [[ "$fixed_domains" == *" $d "* && $alive -eq 0 ]]; then drop_domain "$d"
    else echo "left in ~/Library/Preferences, not clearly this run's: $d.plist"
    fi
  done <<< "$(check_domains)"
}

# run_binary SUITE-DIR BIN [args...]: inside the guard (that of $part, the suite or a piece of it) and in the throwaway home,
# with the preference domains it made removed afterwards
run_binary() {
  local dir="$1" bin="$2"; shift 2
  fresh_home "$dir/home"
  guard_for "$part"
  note_prefs
  local status=0 pidfile="$dir/pid"
  rm -f "$pidfile"
  running_bin="$bin"; running_pidfile="$pidfile"
  # (sh writes its process ID and becomes the program, sandbox-exec and all, so the ID is the program's)
  HOME="$dir/home" CFFIXED_USER_HOME="$dir/home" /bin/sh -c 'echo $$ > "$0"; exec "$@"' "$pidfile" \
    ${guard[@]+"${guard[@]}"} "$bin" "$@" || status=$?
  # (a program that crashed or was stopped lets go of nothing. The backup suite's own volume goes by vol.sh, with whatever else is there)
  [[ -n "$mounted" ]] || images_let_go "$dir" "${suite_temp:-/nonexistent}" || status=1
  clean_prefs "$bin" "$(cat "$pidfile" 2>/dev/null)"
  running_bin=""
  return $status
}

# the kit suite: the shared modules' own suites, cl_kit's Checks/run.sh in the vendored copy (core, runs, auth, claudesignin,
# nokeychain, addressprivacy, menurows). It takes its own build lock and throwaway homes (Vendor/cl_kit-<tag>/Checks/.work, git-ignored;
# with CL_KIT_LOCAL that checkout's own suites, which write in that checkout)
run_kit() {
  local args=(all)
  [[ $build -eq 1 ]] || args+=(--no-build)
  echo "cl_kit $modules_describe ($modules_kit)"
  guard_for kit   # (only says that it runs outside: there is nothing to wrap)
  "$modules_kit/Checks/run.sh" "${args[@]}"
}

# the signin suite (its blocks whose subject left the app are fenced off; signin/PROVENANCE.md says where their rules are checked)
run_signin() {
  local dir="$WORK/signin"; mkdir -p "$dir"
  # Terminal lint: the sign-in window (stage G) sweeps Terminal's kept profiles; the real ones are only ever named by
  # Auth/ClaudeSignIn.swift (TerminalProfiles.system), handed in once by Sources/SignInWindow.swift, never by a suite
  local lint=0 hits
  hits="$(grep -n -E 'com\.apple\.Terminal|TerminalProfiles\.system' "$HERE/signin/main.swift" | grep -v -E '^[0-9]+: *//' || true)"
  if [[ -n "$hits" ]]; then echo "FAIL terminal lint: Checks/signin/main.swift names Terminal's real preferences: $hits"; lint=1; fi
  hits="$(grep -n -E 'TerminalProfiles\.system|com\.apple\.Terminal' "$APP"/Sources/*.swift | grep -v -E ':[0-9]+: *//' | grep -v 'SignInWindow.swift' || true)"
  if [[ -n "$hits" ]]; then echo "FAIL terminal lint: the app names Terminal's real preferences outside SignInWindow.swift: $hits"; lint=1; fi
  [[ $lint -ne 0 ]] || echo "terminal lint: Terminal's real preferences are named in the app only by SignInWindow.swift, and in no suite"
  compile "$dir/cl_audit-checks-signin" "$HERE/signin/main.swift" "$HERE/support/Pages.swift" || return 1
  local status=0
  run_binary "$dir" "$dir/cl_audit-checks-signin" || status=$?
  [[ $lint -eq 0 ]] || status=1
  return $status
}

run_backup() {
  local dir="$WORK/backup"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-backup" "$HERE/backup/main.swift" "$HERE/support/Images.swift" || return 1
  # the suite reads the hostile-zip maker and the zlib probe zips next to its home
  cp "$HERE/backup/mkzips.py" "$dir/mkzips.py"
  fresh_home "$dir/other/backup-test/home"; fresh_home "$dir/other-tz/backup-test/home"   # the child roles' homes (under .work only)
  python3 -I -B "$HERE/backup/xz.py" "$dir/xz" || return 1
  local status=0
  if [[ $volume -eq 1 ]]; then
    mounted="$dir"          # (at_exit unmounts the image, also after an interrupt)
    # (none was mounted: vol.sh let go of what it had, and the suites after this one clear away behind themselves again)
    WORK_BACKUP="$dir" bash "$HERE/backup/vol.sh" up || { mounted=""; return 1; }
    BK_VOL="$dir/vol" run_binary "$dir" "$dir/cl_audit-checks-backup" || status=$?
    WORK_BACKUP="$dir" bash "$HERE/backup/vol.sh" down || status=1
    mounted=""
    # (run_binary left every image alone while the volume was mounted: vol.sh let go of those in the suite's folder, these are the others)
    images_let_go "${suite_temp:-/nonexistent}" || status=1
  else
    run_binary "$dir" "$dir/cl_audit-checks-backup" || status=$?
  fi
  return $status
}

run_surfaces() {
  local dir="$WORK/surfaces"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-surfaces" "$HERE/surfaces/main.swift" "$HERE/support/Pages.swift" || return 1
  run_binary "$dir" "$dir/cl_audit-checks-surfaces"
}

# the Dock tile plug-in, its scenarios each in a sandboxed child of the suite (Checks/docktile/main.swift)
run_docktile() {
  local dir="$WORK/docktile"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-docktile" "$HERE/docktile/main.swift" || return 1
  # it runs outside the guard and its children post real notices: under names of this run's own, which nothing else on the Mac hears
  # (NoticeNames, Sources/PluginProfile.swift). The suite refuses to start without
  local -x CL_AUDIT_NOTICE_PREFIX="test.$$." CL_AUDIT_EXCHANGE_NOTICE_PREFIX="test.$$."
  local status=0
  run_binary "$dir" "$dir/cl_audit-checks-docktile" || status=$?
  dock_programs_hold "$dir" || status=1
  return $status
}

# What the two small programs that draw a Dock icon hold, on their own builds here (build.sh's recipe, scripts/dock-programs.sh): neither
# has a view, a sign-in, the Keychain, a program runner, the network or agent-usage in it. Read from the files (scripts/isolation.sh);
# neither is started. The suite's own program, which has all of it, must be refused for each: a check that sees nothing proves nothing.
dock_programs_hold() {
  local dir="$1" out="$1/programs" what bad=0
  if [[ $build -eq 1 ]]; then
    rm -rf "$out"; mkdir -p "$out"
    # (every step's own status counts, the signing's too: what it said is shown when one fails)
    /usr/bin/lockf -k "$LOCK" bash -c 'repo="$1"; . "$1/scripts/modules.sh" && . "$1/scripts/dock-programs.sh" || exit 1
      build_dock_tile "$2" "$3" && build_icon_host "$2" "$3" && dsymutil -o "$2/AuditIconHost.dSYM" "$2/AuditIconHost" && strip -S -x "$2/AuditIconHost" \
        && codesign --force --sign - "$2/AuditIconHost"' _ "$APP" "$out" "$MODS" > "$out/build.log" 2>&1 \
      || { tail -n 20 "$out/build.log" >&2; echo "build or signing failed: the Dock tile plug-in and the Dock icon host" >&2; return 1; }
  fi
  [[ -f "$out/DockTile" && -f "$out/AuditIconHost" && -d "$out/AuditIconHost.dSYM" ]] || { echo "not built: the Dock tile plug-in and the Dock icon host" >&2; return 1; }
  codesign --verify --strict "$out/AuditIconHost" || { echo "FAIL AuditIconHost: its signature doesn't hold" >&2; bad=1; }
  isolated DockTile "$out/DockTile" "" usage swiftui charts keychain runs auth network foreign || bad=1
  isolated AuditIconHost "$out/AuditIconHost" "$out/AuditIconHost.dSYM" entitlements usage keychain runs auth network charts swiftui foreign || bad=1
  for what in usage swiftui charts widgetkit sessions keychain runs auth network; do
    if isolated "the suite's own program" "$dir/cl_audit-checks-docktile" "" "$what" >/dev/null 2>&1; then
      echo "FAIL isolation: \"$what\" isn't seen in a program that has it" >&2; bad=1
    fi
  done
  # the host itself with no signature, and with an entitlement: each refused, and for that; as it is, it passes
  local odd="$out/refused"; rm -rf "$odd"; mkdir -p "$odd"
  cp "$out/AuditIconHost" "$odd/unsigned" && codesign --remove-signature "$odd/unsigned" \
    && cp "$out/AuditIconHost" "$odd/entitled" \
    && printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' '<plist version="1.0"><dict><key>com.apple.security.cs.disable-library-validation</key><true/></dict></plist>' > "$odd/one.plist" \
    && codesign --force --sign - --entitlements "$odd/one.plist" "$odd/entitled" 2>/dev/null && codesign --verify --strict "$odd/entitled" \
    || { echo "FAIL isolation: the unsigned and the entitled copy can't be made" >&2; bad=1; }
  isolation_refuses "its signature can't be read" "$odd/unsigned" entitlements || bad=1
  isolation_refuses "holds entitlement" "$odd/entitled" entitlements || bad=1
  # and a look that can't be had is none: strings failing, or saying nothing
  (strings() { return 1; }; isolation_refuses "its text can't be read" "$out/AuditIconHost" keychain) || bad=1
  (strings() { :; }; isolation_refuses "its text can't be read" "$out/AuditIconHost" keychain) || bad=1
  [[ $bad -ne 0 ]] || echo "isolation: the Dock tile plug-in and the Dock icon host hold none of it, the same look finds each in a program that does, and an unsigned or entitled host is refused"
  return $bad
}

# isolation_refuses WHY FILE WHAT: the look (scripts/isolation.sh) fails for the file, and says WHY
isolation_refuses() {
  local said
  if said="$(isolated "${2##*/}" "$2" "" "$3" 2>&1)" || ! grep -qF "FAIL ${2##*/}: $1" <<< "$said"; then
    echo "FAIL isolation: ${2##*/} isn't refused with \"$1\": $said" >&2; return 1
  fi
}

# what cl_audit took back from cl_kit (Checks/reader/main.swift): the app's sources and the kit's modules, as the other suites
run_reader() {
  local dir="$WORK/reader"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-reader" "$HERE/reader/main.swift" || return 1
  local status=0
  run_binary "$dir" "$dir/cl_audit-checks-reader" || status=$?
  # the one check that needs notices between programs, in a process of its own (Checks/guard/exceptions.sh)
  part=reader-notice
  run_binary "$dir" "$dir/cl_audit-checks-reader" --notice-only || status=$?
  return $status
}

# Claude's service status on fixture JSON (Checks/claudestatus/main.swift): the app's sources, no network
run_claudestatus() {
  local dir="$WORK/claudestatus"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-claudestatus" "$HERE/claudestatus/main.swift" || return 1
  run_binary "$dir" "$dir/cl_audit-checks-claudestatus"
}

run_accounts() {
  local dir="$WORK/accounts"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-accounts" "$HERE/accounts/main.swift" || return 1
  run_binary "$dir" "$dir/cl_audit-checks-accounts"
}

run_firstrun() {
  local dir="$WORK/firstrun"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-firstrun" "$HERE/firstrun/main.swift" || return 1
  run_binary "$dir" "$dir/cl_audit-checks-firstrun"
}

# the retention suite points the organisation's managed-settings sources at folders inside its throwaway home
run_retention() {
  local dir="$WORK/retention"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-retention" "$HERE/retention/main.swift" || return 1
  run_binary "$dir" "$dir/cl_audit-checks-retention"
}

# the setup suite: Claude Code's setup in Export, Import, Backup and Restore; the hostile-zip maker is read next to its home
run_setup() {
  local dir="$WORK/setup"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-setup" "$HERE/setup/main.swift" "$HERE/support/Images.swift" || return 1
  cp "$HERE/setup/mkhostile.py" "$dir/mkhostile.py"
  run_binary "$dir" "$dir/cl_audit-checks-setup"
}

# the window suite: the Claude window's MCP settings and scheduled tasks in Export, Import, Backup and Restore
run_window() {
  local dir="$WORK/window"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-window" "$HERE/window/main.swift" "$HERE/support/Images.swift" || return 1
  run_binary "$dir" "$dir/cl_audit-checks-window"
}

# the move suite: a move to another Mac. It runs itself a second time (MOVE_ROLE=b) in a second fresh home, the new Mac's stand-in;
# the file goes between them in Checks/.work/move/shared
run_move() {
  local dir="$WORK/move"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-move" "$HERE/move/main.swift" "$HERE/support/Images.swift" || return 1
  fresh_home "$dir/b/home"
  rm -rf "$dir/shared"
  run_binary "$dir" "$dir/cl_audit-checks-move"
}

# the resume suite: like move, a second fresh home (RESUME_ROLE=b); the fake projects and their git repos in Checks/.work/resume/code
run_resume() {
  local dir="$WORK/resume"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-resume" "$HERE/resume/main.swift" "$HERE/support/Images.swift" || return 1
  fresh_home "$dir/b/home"
  rm -rf "$dir/shared" "$dir/code"
  run_binary "$dir" "$dir/cl_audit-checks-resume"
}

# the sidefiles suite: like resume, a second fresh home (SIDE_ROLE=b); the fake projects in Checks/.work/sidefiles/code
run_sidefiles() {
  local dir="$WORK/sidefiles"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-sidefiles" "$HERE/sidefiles/main.swift" "$HERE/support/Images.swift" || return 1
  fresh_home "$dir/b/home"
  rm -rf "$dir/shared" "$dir/code"
  run_binary "$dir" "$dir/cl_audit-checks-sidefiles"
}

# the limit history (Checks/limithistory/main.swift): snapshots, the join, pace and the spike alert, in a throwaway home
run_limithistory() {
  local dir="$WORK/limithistory"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-limithistory" "$HERE/limithistory/main.swift" || return 1
  run_binary "$dir" "$dir/cl_audit-checks-limithistory"
}

# the capacity model (Checks/capacity/main.swift): made-up profiles, records and histories, a throwaway home
run_capacity() {
  local dir="$WORK/capacity"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-capacity" "$HERE/capacity/main.swift" || return 1
  run_binary "$dir" "$dir/cl_audit-checks-capacity"
}

# the readings shared with other programs, on peers this suite makes in its own home (Checks/exchange/main.swift)
run_exchange() {
  local dir="$WORK/exchange"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-exchange" "$HERE/exchange/main.swift" || return 1
  run_binary "$dir" "$dir/cl_audit-checks-exchange"
}

# the subscription register (Checks/register/main.swift): made-up billing settings in a preference domain of the run's own
run_register() {
  local dir="$WORK/register"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-register" "$HERE/register/main.swift" || return 1
  run_binary "$dir" "$dir/cl_audit-checks-register"
}

# Uninstall's moves and the wait before its question (Checks/removal/main.swift): the Trash is a folder of the suite's home
run_removal() {
  local dir="$WORK/removal"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-removal" "$HERE/removal/main.swift" || return 1
  run_binary "$dir" "$dir/cl_audit-checks-removal"
}

# a profile turned off (Checks/profiles/main.swift): the agent, the screens and its page, on made-up profiles
run_profiles() {
  local dir="$WORK/profiles"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-profiles" "$HERE/profiles/main.swift" "$HERE/support/Pages.swift" || return 1
  run_binary "$dir" "$dir/cl_audit-checks-profiles"
}

# the word on a newer cl_audit (Checks/updates/main.swift): GitHub is a stand-in, no request is made
run_updates() {
  local dir="$WORK/updates"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-updates" "$HERE/updates/main.swift" || return 1
  run_binary "$dir" "$dir/cl_audit-checks-updates"
}

# Diagnostics (Checks/doctor/main.swift): a made-up Mac in the suite's home
run_doctor() {
  local dir="$WORK/doctor"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-doctor" "$HERE/doctor/main.swift" || return 1
  run_binary "$dir" "$dir/cl_audit-checks-doctor"
}

# the storage measurement (Checks/storage/main.swift): its one source and the suite, none of the app's
run_storage() {
  local dir="$WORK/storage"; mkdir -p "$dir"
  local bin="$dir/cl_audit-checks-storage"
  if [[ $build -eq 1 ]]; then
    rm -f "$bin"
    /usr/bin/lockf -k "$LOCK" swiftc -Onone -swift-version 6 -target arm64-apple-macos13.0 -o "$bin" "$HERE/storage/main.swift" \
      "$APP/Sources/StorageMeasure.swift" 2>&1 | grep -E "error" || true
  fi
  [[ -x "$bin" ]] || { echo "compile failed: $bin" >&2; return 1; }
  run_binary "$dir" "$bin"
}

# backups by content, their retention and the journal's rotation (Checks/storagecas/main.swift): those sources, SafeFS and the screens module
run_storagecas() {
  local dir="$WORK/storagecas"; mkdir -p "$dir"
  local bin="$dir/cl_audit-checks-storagecas"
  if [[ $build -eq 1 ]]; then
    rm -f "$bin"
    # (-D CL_AUDIT_TESTING: a crash, a damaged byte or a writer can be put between two steps, seams only a test build has. -O for the
    # sources' own loops over megabytes)
    /usr/bin/lockf -k "$LOCK" swiftc -O -swift-version 6 -target arm64-apple-macos14.0 -D CL_AUDIT_TESTING -o "$bin" "$HERE/storagecas/main.swift" \
      "$APP/Sources/BackupCAS.swift" "$APP/Sources/BackupRetention.swift" "$APP/Sources/JournalRotation.swift" "$APP/Sources/StorageMeasure.swift" \
      ${local_lib[@]+"${local_lib[@]}"} "${screens_lib[@]}" -lSafeFS "${frameworks[@]}" 2>&1 | grep -E "error" || true
  fi
  [[ -x "$bin" ]] || { echo "compile failed: $bin" >&2; return 1; }
  # (a run that was cut off left folders nothing may be written in, which can't be emptied)
  [[ ! -d "$dir/home" ]] || find "$dir/home" -type d ! -perm -700 -exec chmod u+rwx {} \;
  rm -rf "$dir/out"
  # (the page's sizes read "10 GB" whatever the Mac's language is, as in run_render)
  run_binary "$dir" "$bin" -AppleLocale en_GB -AppleLanguages "(en-GB)"
}

# the non-Claude tool profiles sidecar store and provider capabilities (Checks/tools/tool_profiles_check.swift):
# Foundation + Darwin only, none of the app's other sources or kit modules
run_toolprofiles() {
  local dir="$WORK/toolprofiles"; mkdir -p "$dir"
  local bin="$dir/cl_audit-checks-toolprofiles"
  if [[ $build -eq 1 ]]; then
    rm -f "$bin"
    /usr/bin/lockf -k "$LOCK" swiftc -Onone -swift-version 6 -target arm64-apple-macos13.0 -parse-as-library -o "$bin" \
      "$HERE/tools/tool_profiles_check.swift" "$APP/Sources/ProviderCapabilities.swift" "$APP/Sources/ToolProfiles.swift" \
      "$APP/Sources/ToolCollector.swift" "$APP/Sources/ToolCatalog.swift" 2>&1 | grep -E "error" || true
  fi
  [[ -x "$bin" ]] || { echo "compile failed: $bin" >&2; return 1; }
  run_binary "$dir" "$bin"
}

# the agent lease and UNIX-domain IPC server/client (Checks/tools/audit_ipc_check.swift):
# Swift 6, Foundation + Darwin only, none of the app's other sources or kit modules
run_auditipc() {
  local dir="$WORK/auditipc"; mkdir -p "$dir"
  local bin="$dir/cl_audit-checks-auditipc"
  if [[ $build -eq 1 ]]; then
    rm -f "$bin"
    /usr/bin/lockf -k "$LOCK" swiftc -Onone -swift-version 6 -target arm64-apple-macos13.0 -parse-as-library -o "$bin" \
      "$HERE/tools/audit_ipc_check.swift" "$APP/Sources/AuditIPC.swift" \
      2>&1 | grep -E "error" || true
  fi
  [[ -x "$bin" ]] || { echo "compile failed: $bin" >&2; return 1; }
  run_binary "$dir" "$bin"
}

# the accounts JSON store, three-way merge and lock discipline (Checks/tools/audit_store_check.swift):
# Swift 6, Foundation + Darwin only, none of the app's other sources or kit modules
run_auditstore() {
  local dir="$WORK/auditstore"; mkdir -p "$dir"
  local bin="$dir/cl_audit-checks-auditstore"
  if [[ $build -eq 1 ]]; then
    rm -f "$bin"
    /usr/bin/lockf -k "$LOCK" swiftc -Onone -swift-version 6 -target arm64-apple-macos13.0 -parse-as-library -o "$bin" \
      "$HERE/tools/audit_store_check.swift" "$APP/Sources/AuditStore.swift" \
      2>&1 | grep -E "error" || true
  fi
  [[ -x "$bin" ]] || { echo "compile failed: $bin" >&2; return 1; }
  run_binary "$dir" "$bin"
}

# the Dock batch planner, vanish quarantine and locked reconciler (Checks/tools/dock_batcher_check.swift):
# Swift 6, Foundation + Darwin only, none of the app's other sources or kit modules
run_dockbatcher() {
  local dir="$WORK/dockbatcher"; mkdir -p "$dir"
  local bin="$dir/cl_audit-checks-dockbatcher"
  if [[ $build -eq 1 ]]; then
    rm -f "$bin"
    /usr/bin/lockf -k "$LOCK" swiftc -Onone -swift-version 6 -target arm64-apple-macos13.0 -parse-as-library -o "$bin" \
      "$HERE/tools/dock_batcher_check.swift" "$APP/Sources/DockBatcher.swift" \
      2>&1 | grep -E "error" || true
  fi
  [[ -x "$bin" ]] || { echo "compile failed: $bin" >&2; return 1; }
  run_binary "$dir" "$bin"
}

# the Dock icon host bundle fingerprint, canonical plist digest and atomic bundle swap (Checks/tools/icon_host_integrity_check.swift):
# Swift 6, Foundation + Darwin + CryptoKit only, none of the app's other sources or kit modules
run_iconhostintegrity() {
  local dir="$WORK/iconhostintegrity"; mkdir -p "$dir"
  local bin="$dir/cl_audit-checks-iconhostintegrity"
  if [[ $build -eq 1 ]]; then
    rm -f "$bin"
    /usr/bin/lockf -k "$LOCK" swiftc -Onone -swift-version 6 -target arm64-apple-macos13.0 -parse-as-library -o "$bin" \
      "$HERE/tools/icon_host_integrity_check.swift" "$APP/Sources/IconHostIntegrity.swift" \
      2>&1 | grep -E "error" || true
  fi
  [[ -x "$bin" ]] || { echo "compile failed: $bin" >&2; return 1; }
  run_binary "$dir" "$bin"
}

# non-Claude tool collection gating, scheduling, migration, alerts and Terminal launch (Checks/tools/tool_collector_check.swift):
# Swift 6, Foundation + Darwin only, none of the app's other sources or kit modules
run_toolcollector() {
  local dir="$WORK/toolcollector"; mkdir -p "$dir"
  local bin="$dir/cl_audit-checks-toolcollector"
  if [[ $build -eq 1 ]]; then
    rm -f "$bin"
    /usr/bin/lockf -k "$LOCK" swiftc -Onone -swift-version 6 -target arm64-apple-macos13.0 -parse-as-library -o "$bin" \
      "$HERE/tools/tool_collector_check.swift" "$APP/Sources/ProviderCapabilities.swift" "$APP/Sources/ToolProfiles.swift" "$APP/Sources/ToolCollector.swift" \
      2>&1 | grep -E "error" || true
  fi
  [[ -x "$bin" ]] || { echo "compile failed: $bin" >&2; return 1; }
  run_binary "$dir" "$bin"
}

# the stats card's numbers: the app's sources and the suite's fixture replies; no session file is read
run_statsfacts() {
  local dir="$WORK/statsfacts"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-statsfacts" "$HERE/statsfacts/main.swift" || return 1
  run_binary "$dir" "$dir/cl_audit-checks-statsfacts"
}

# the usage contract's cases (Contract/cases/*.json) through the app's own functions: the app's sources and no more, no network and no
# file of the Mac; the cases folder is the one argument
run_contract() {
  local dir="$WORK/contract"; mkdir -p "$dir"
  compile "$dir/cl_audit-checks-contract" "$HERE/contract/main.swift" || return 1
  run_binary "$dir" "$dir/cl_audit-checks-contract" "$APP/Contract/cases"
}

run_render() {
  local status=0 dir
  dir="$WORK/render/pages"; mkdir -p "$dir"
  rm -rf "$dir/raw" "$dir/out"; mkdir -p "$dir/raw" "$dir/out"
  if compile "$dir/cl_audit-checks-render-pages" "$HERE/render/pages/main.swift" "$HERE/support/Pages.swift" "$HERE/support/Images.swift"; then
    # (-AppleLocale/-AppleLanguages: the pictures read the same whatever the Mac's region is, "21 Dec" and not "21. Dec" on an en_DE Mac;
    #  the capacity card and the billing pages format with the process's locale, and only a launch argument sets it, not a default set at run time)
    run_binary "$dir" "$dir/cl_audit-checks-render-pages" "$dir/raw" -AppleLocale en_GB -AppleLanguages "(en-GB)" || status=$?
    # the pages are drawn in tall windows: crop the empty bottom (needs Pillow; without it the raw pictures stay)
    python3 -I -B "$HERE/render/trim.py" "$dir/raw" "$dir/out" >/dev/null 2>&1 || true
  else status=1; fi
  dir="$WORK/render/firstrun"; mkdir -p "$dir"
  rm -rf "$dir/out"; mkdir -p "$dir/out"
  if compile "$dir/cl_audit-checks-render-firstrun" "$HERE/render/firstrun/main.swift"; then
    run_binary "$dir" "$dir/cl_audit-checks-render-firstrun" "$dir/out" || status=$?
  else status=1; fi
  echo "pictures: $WORK/render/pages/raw ($(ls "$WORK/render/pages/raw" 2>/dev/null | wc -l | tr -d ' ')), $WORK/render/firstrun/out ($(ls "$WORK/render/firstrun/out" 2>/dev/null | wc -l | tr -d ' '))"
  return $status
}

# the gallery: cl_ui's controls in every face (Gallery/main.swift of the vendored cl_ui tag, or of CL_UI_LOCAL's worktree: $ui_root),
# built against cl_ui alone
run_gallery() {
  local dir="$WORK/gallery"; mkdir -p "$dir"
  local bin="$dir/cl_audit-checks-gallery"
  [[ -f "$ui_root/Gallery/main.swift" ]] || { echo "no Gallery/main.swift in $ui_root" >&2; return 1; }
  if [[ $build -eq 1 ]]; then
    local ui_flags=(); while IFS= read -r f; do ui_flags+=("$f"); done < <(printf '%s\n' -L "$MODS" -lcl_ui; ui_views_link "$MODS")
    rm -f "$bin"
    # (at the apps' target, macOS 13, as cl_ui itself is built: a control needing macOS 14 fails here)
    /usr/bin/lockf -k "$LOCK" swiftc -Onone -swift-version 5 -target "$kit_target" -o "$bin" "$ui_root/Gallery/main.swift" \
      "${ui_flags[@]}" 2>&1 | grep -E "error" || true
  fi
  [[ -x "$bin" ]] || { echo "compile failed: $bin" >&2; return 1; }
  rm -rf "$dir/out"; mkdir -p "$dir/out"
  local status=0
  run_binary "$dir" "$bin" "$dir/out" || status=$?
  echo "pictures: $dir/out ($(ls "$dir/out" 2>/dev/null | wc -l | tr -d ' '))"
  return $status
}

# the UI guard's own checks (Checks/uiguard.sh): plants views and imports in a copy of Sources/ and Agent/, which hold none; no compile and no home. It is a shell
# script with no suite program, so it isn't in the sandbox
run_uiguard() {
  "$HERE/uiguard.sh"
}

# the agent's launcher (Checks/launcher.sh): a shell script and a compile of 26 lines of C, no home and no sandbox
run_launcher() {
  "$HERE/launcher.sh"
}

# the screens module on its own (Checks/audit_ui/main.swift): built like the app's modules, linked without the app's sources
run_audit_ui() {
  local dir="$WORK/audit_ui"; mkdir -p "$dir"
  local bin="$dir/cl_audit-checks-audit_ui"
  if [[ $build -eq 1 ]]; then
    rm -f "$bin"
    /usr/bin/lockf -k "$LOCK" swiftc -Onone -swift-version 5 -target arm64-apple-macos14.0 -o "$bin" "$HERE/audit_ui/main.swift" \
      ${local_lib[@]+"${local_lib[@]}"} "${screens_lib[@]}" "${frameworks[@]}" 2>&1 | grep -E "error" || true
  fi
  [[ -x "$bin" ]] || { echo "compile failed: $bin" >&2; return 1; }
  run_binary "$dir" "$bin"
}

run_scan() {
  local dir="$WORK/scan"; mkdir -p "$dir"
  # the keys are the app's own SecretScan's (Sources/SecretScan.swift): a tool that doesn't build fails the scan, never skips it
  # (compile takes the old binary away before building, and with --no-build insists one is there)
  compile "$dir/cl_audit-checks-scan" "$HERE/tools/secretscan/main.swift" && [[ -x "$dir/cl_audit-checks-scan" ]] \
    || { echo "scan: the secretscan tool didn't build: the key check can't run (red)"; return 1; }
  local st=0
  # a word list the person names may lie where the guard can't read: the scan gets a copy of it, removed after
  if [[ -n "${LEAKWORDS:-}" && -f "${LEAKWORDS:-}" ]]; then
    words_copy="$dir/leakwords"
    cp -- "$LEAKWORDS" "$words_copy" || return 1
    local -x LEAKWORDS="$words_copy"
  fi
  # as every suite's program: in the guard and a throwaway home (its python is the system's)
  fresh_home "$dir/home"
  local -x HOME="$dir/home" CFFIXED_USER_HOME="$dir/home"
  local python=/usr/bin/python3
  guard_for "$part"
  note_prefs
  running_bin="$dir/cl_audit-checks-scan"; running_pidfile=/dev/null
  (cd "$HERE" && find . -path ./.work -prune -o -type f -print0 | xargs -0 ${guard[@]+"${guard[@]}"} "$dir/cl_audit-checks-scan") || st=1
  # (the contract's cases are made-up data that another program is told to copy: the same scan over them)
  [[ ! -d "$APP/Contract" ]] \
    || (cd "$APP" && find Contract docs/contract -type f -print0 | xargs -0 ${guard[@]+"${guard[@]}"} "$dir/cl_audit-checks-scan") || st=1
  ${guard[@]+"${guard[@]}"} "$python" -I -B "$HERE/tools/leakscan.py" --self-test || st=1
  # real addresses, ids, personal paths and names too; the keys of these same files were the pass above's
  # (and the contract's cases and spec, made-up data that other programs are told to copy)
  ${guard[@]+"${guard[@]}"} "$python" -I -B "$HERE/tools/leakscan.py" "$HERE" "$APP/Contract" "$APP/docs/contract" --no-keys || st=1
  # leakscan without the tool refuses to run (exit 2), and with it finds a key the engine knows (made here, never committed)
  local probe="$dir/probe"; rm -rf "$probe"; mkdir -p "$probe"
  printf 'token: %s\n' "ghp_$(printf 'a%.0s' {1..36})" > "$probe/k.txt"
  local without=0; SECRETSCAN= ${guard[@]+"${guard[@]}"} "$python" -I -B "$HERE/tools/leakscan.py" "$probe" >/dev/null 2>&1 || without=$?
  local with=0; SECRETSCAN="$dir/cl_audit-checks-scan" ${guard[@]+"${guard[@]}"} "$python" -I -B "$HERE/tools/leakscan.py" "$probe" >"$probe.out" 2>&1 || with=$?
  clean_prefs "$dir/cl_audit-checks-scan"
  running_bin=""
  [[ -z "$words_copy" ]] || { rm -f -- "${words_copy:?}"; words_copy=""; }
  if [[ $without -eq 2 && $with -eq 1 ]] && grep -q 'secret (github)' "$probe.out"; then
    echo "scan: leakscan.py refuses to run without the secretscan tool, and finds the engine's keys through it"
  else
    echo "scan: leakscan.py's key check is wrong (without the tool: exit $without, want 2; with it: exit $with, want 1)"; st=1
  fi
  rm -rf "$probe" "$probe.out"
  return $st
}

overall=0; skipped=""
for s in "${suites[@]}"; do
  # (a name that reaches here without CL_AUDIT_DISTURB came from `all`: naming one is refused above)
  if [[ $disturb -eq 0 ]] && why="$(disturbs "$s")"; then
    echo "=== $s SKIPPED: $why (CL_AUDIT_DISTURB=1 runs it)"; skipped="$skipped $s"; continue
  fi
  echo "=== $s"
  part="$s"
  "run_${s}"; st=$?
  echo "=== $s exit $st"
  [[ $st -eq 0 ]] || overall=1
done
[[ -z "$skipped" ]] || echo "skipped:$skipped"
[[ $unguarded -eq 0 ]] || echo "!!! THE GUARD WAS OFF for this run (CL_AUDIT_UNGUARDED=1) !!!"
exit $overall
