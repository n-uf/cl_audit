# Sourced by scripts/app-report.sh and Checks/run.sh: what a small program of cl_audit's must not hold, read from the built file
# (nm, otool, strings, codesign: nothing is started). A list on the compile line says what was meant; this says what came out.
#
#   isolated NAME FILE DSYM WHAT...     DSYM: its symbol file ("" when there is none), read too when its UUID is FILE's own, as a stripped
#                                       program lists only what it imports. Prints one line per WHAT; fails when any is there, or when the
#                                       file lists no symbol or text at all, or its signature can't be read (a count of zero would prove nothing).
#
# WHAT: usage         agent-usage's library and cl_kit's modules over it (_au_*, AgentUsageExchange, AgentUsageDirect)
#       swiftui       SwiftUI, linked or used
#       charts        Charts, linked or used
#       widgetkit     WidgetKit, linked or used
#       sessions      what moves, backs up, exports, imports or restores sessions, the settings' model, compact storage's keeper, Uninstall's sheet
#                     (names of the app's own types: read from the symbols, a symbol file's included, and from the text, where Swift's
#                     reflection metadata catches those types even when no .dSYM sits beside the binary)
#       keychain      Security.framework, its functions, or the path of /usr/bin/security
#       runs          cl_kit's Runs, posix_spawn, or NSTask (what starts programs)
#       auth          cl_kit's ClaudeAuth (what reads a sign-in)
#       network       URLSession
#       foreign       a library that isn't the system's
#       entitlements  any entitlement in its signature
program_uuid() { dwarfdump --uuid "$1" 2>/dev/null | awk '{ print $2; exit }'; }

isolated() {
  local name="$1" file="$2" dsym="$3" bad=0 what libs own syms text found said; shift 3
  syms="$(nm "$file" 2>/dev/null | awk '{ print $NF }')"
  if [ -n "$dsym" ] && [ -d "$dsym" ]; then
    if [ -n "$(program_uuid "$file")" ] && [ "$(program_uuid "$file")" = "$(program_uuid "$dsym")" ]; then
      syms="$syms"$'\n'"$(nm "$dsym"/Contents/Resources/DWARF/* 2>/dev/null | awk '{ print $NF }')"
      echo "$name: read with its symbol file (UUID $(program_uuid "$file"))"
    else echo "FAIL $name: ${dsym##*/} isn't this build's (another UUID)" >&2; bad=1; fi
  fi
  [ "$(grep -c . <<< "$syms")" -gt 0 ] || { echo "FAIL $name: its symbols can't be listed" >&2; return 1; }
  own="$(otool -D "$file" 2>/dev/null | tail -n +2)"                  # (a library lists itself first)
  libs="$(otool -L "$file" 2>/dev/null | awk 'NR > 1 { print $1 }' | grep -vxF -- "${own:-no name of its own}" || true)"
  [ -n "$libs" ] || { echo "FAIL $name: the libraries it links can't be listed" >&2; return 1; }
  text="$(strings -a "$file" 2>/dev/null)" && [ -n "$text" ] || { echo "FAIL $name: its text can't be read" >&2; return 1; }
  for what in "$@"; do
    case "$what" in
      usage) said="agent-usage"; found="$(grep -E '^_au_|18AgentUsageExchange|16AgentUsageDirect' <<< "$syms" || true)" ;;
      swiftui) said="SwiftUI"; found="$(grep -E '/SwiftUI(Core)?\.framework/' <<< "$libs" || true; grep -E '7SwiftUI' <<< "$syms" || true)" ;;
      charts) said="Charts"; found="$(grep -F '/Charts.framework/' <<< "$libs" || true; grep -E '\$s6Charts' <<< "$syms" || true)" ;;
      widgetkit) said="WidgetKit"; found="$(grep -F '/WidgetKit.framework/' <<< "$libs" || true; grep -F '9WidgetKit' <<< "$syms" || true)" ;;
      sessions) said="sessions, settings or Uninstall code"
        local names='SessionsBackup|SessionsRestore|SessionsImport|SessionsExport|SessionsRepoint|BackupCAS|SwitchEngine|SettingsModel|StorageKeeper|UninstallUI'
        found="$(grep -E "$names" <<< "$syms" || true; grep -E "$names" <<< "$text" || true)" ;;
      keychain) said="Keychain or Security"
        found="$(grep -F '/Security.framework/' <<< "$libs" || true; grep -E '^_(Sec[A-Z]|kSec[A-Z])|SecItem|SecKeychain' <<< "$syms" || true; grep -F '/usr/bin/security' <<< "$text" || true)" ;;
      runs) said="Runs"; found="$(grep -E '\$s4Runs|posix_spawn|NSTask' <<< "$syms" || true)" ;;
      auth) said="ClaudeAuth"; found="$(grep -E '\$s10ClaudeAuth' <<< "$syms" || true)" ;;
      network) said="URLSession"; found="$(grep -F 'URLSession' <<< "$syms" || true)" ;;
      foreign) said="library not the system's"; found="$(grep -vE '^(/usr/lib/|/System/Library/)' <<< "$libs" || true)" ;;
      entitlements) said="entitlement"
        # (codesign failing, as on a file with no signature, says nothing of what it holds: that is no "0")
        found="$(set -o pipefail; codesign -d --entitlements - --xml "$file" 2>/dev/null | tr -d '\0')" \
          || { echo "FAIL $name: its signature can't be read" >&2; bad=1; continue; } ;;
      *) echo "isolated: what is $what?" >&2; return 1 ;;
    esac
    found="$(grep -v '^$' <<< "$found" || true)"
    if [ -z "$found" ]; then echo "$name: 0 $said"
    else echo "FAIL $name: holds $said ($(wc -l <<< "$found" | tr -d ' ')), as $(head -n 1 <<< "$found" | cut -c1-120)" >&2; bad=1; fi
  done
  return $bad
}
