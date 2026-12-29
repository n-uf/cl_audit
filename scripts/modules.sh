# Sourced by build.sh and the check scripts (needs $repo): the shared modules cl_audit compiles from source, by the libraries' own
# recipes (their scripts/modules.sh); this file only points them at a folder and stamps what they build.
#
# cl_kit (n-uf/cl_kit 2.0, the logic shared with cl_quick), from the tag Vendor/CL_KIT names (Vendor/cl_kit-<tag>/; scripts/vendor.sh
# copies one):
#
#   build_modules OUT [swiftc flags...]                        the seven layers: ProfileCore, SafeFS (both as an app extension may use
#                                                              them), Runs, ClaudeAuth, ClaudeHooks, SafeNet, AppLifecycle
#   build_direct OUT [swiftc flags...]                         AgentUsageExchange and AgentUsageDirect, after build_modules into OUT:
#                                                              the two that call agent-usage's library
#   build_privacy OUT [swiftc flags...]                        AddressPrivacy (as an app extension may use it)
#   build_menurows OUT [swiftc flags...]                       MenuRows, after build_privacy into OUT
#   app_link OUT LIBRARY                                       the flags that link all of them and agent-usage's consumer LIBRARY into
#                                                              the app, one per line, each before the ones it needs
#   modules_link, privacy_link, menurows_link OUT              the same for the seven layers, AddressPrivacy, MenuRows alone
#   module_sources Core|SafeFS|Run|… [left-out names...]       a module's sources, one path per line
#   modules_kit, modules_tag, modules_ident                    the folder it is built from, its tag, what the stamps count
#
# cl_ui (n-uf/cl_ui 2.0, the look), from the tag Vendor/CL_UI names:
#
#   build_ui OUT [swiftc flags...]                             CLUITokens (the look as values, no SwiftUI: all the Dock tile links),
#                                                              CLUI (the views over it) and cl_ui (CLUI under its old name, which
#                                                              the library's own gallery imports), each as an app extension may use it
#   ui_views_link OUT, ui_tokens_link OUT                      the flags that link the views with the tokens, or the tokens alone
#   ui_root, ui_tag, ui_ident                                  as the kit's
#
# While CL_KIT_LOCAL=<a cl_kit checkout> or CL_UI_LOCAL=<a cl_ui checkout> is set, that checkout is built instead of the tag, for a try
# before a tag exists: one loud line says so (cl_kit: LOCAL <path> <git describe --dirty>), the stamps count its path and commit, and
# nothing that gets committed changes. build.sh then refuses to install, scripts/release.sh to release, and `vendor.sh --check` leaves
# the vendored copy out meanwhile. (AGENT_USAGE_LOCAL: scripts/agent-usage.sh.)
#
# cl_audit's own internal modules (Modules/<name>/*.swift), each built by one generic recipe:
#
#   build_module NAME SRCDIR OUT [swiftc flags...]             lints SRCDIR (module_lint), then builds NAME into OUT as a
#                                                              static library and its .swiftmodule (OUT must hold what it
#                                                              imports, or else the folder $module_from names), in the Swift 6 mode
#   build_local_modules OUT [swiftc flags...]                  builds every Modules/<name>/ in module_order into OUT, after
#                                                              cl_kit's and cl_ui's; removes what OUT still holds of a module
#                                                              whose folder is gone. -O is ship_flags here (below)
#   build_widget_modules OUT [swiftc flags...]                 the same modules once more, into OUT/widget, file by file as the flags
#                                                              say: for the widget, which takes little of them (below)
#   local_modules_link OUT                                     prints the flags that link them and cl_ui's, one per line, a module
#                                                              before the ones it imports: put them before the kit's
#   widget_modules_link OUT                                    the same with the widget's copies of them
#   module_lint NAME SRCDIR                                    what NAME may import and must not contain (module_rules)
#
#   ship_flags                                                 how the programs that ship are compiled where their size counts: the app,
#                                                              its own modules, the Dock tile plug-in and the Dock icon host
#
# Every module, the libraries' included, is skipped when nothing it's built from changed: a content stamp (module_stamp: a hash
# of its sorted sources, its flags, the recipe (the target, this file, the kit's modules.sh and cl_ui's), `swiftc --version` and the
# stamps of the modules it imports) is kept in OUT/<stamp>.stamp and compared first. The libraries' own recipes aren't changed:
# the stamps wrap them from here. `build.sh --clean` and `Checks/run.sh --clean` remove the module folders first.

# library_folder NAME LOCAL PIN HOW: where one library is built from: LOCAL (a checkout, when it is set) or the vendored tag PIN names.
# Sets library_root, library_tag, library_describe and library_ident.
library_folder() {
  local name="$1" local_path="$2" pin="$3" how="$4"
  if [ -n "$local_path" ]; then
    library_root="$(cd "$local_path" 2>/dev/null && pwd)" || { echo "$name: $local_path is not a folder" >&2; return 1; }
    [ -f "$library_root/scripts/modules.sh" ] || { echo "$name: $library_root is not a $name checkout (no scripts/modules.sh)" >&2; return 1; }
    library_tag=local
    library_describe="$(git -C "$library_root" describe --tags --always --dirty 2>/dev/null || echo no-git)"
    library_ident="local $library_root $(git -C "$library_root" rev-parse HEAD 2>/dev/null || echo no-git) $library_describe"
    return 0
  fi
  [ -f "$pin" ] || { echo "no ${pin#"$repo"/}: run scripts/vendor.sh $how <tag>" >&2; return 1; }
  read -r library_tag _ < "$pin"
  library_root="$repo/Vendor/$name-$library_tag"; library_describe="$library_tag"; library_ident="vendored $library_tag"
  [ -f "$library_root/scripts/modules.sh" ] || { echo "no Vendor/$name-$library_tag: run scripts/vendor.sh $how $library_tag" >&2; return 1; }
}

library_folder cl_kit "${CL_KIT_LOCAL:-}" "$repo/Vendor/CL_KIT" kit || return 1
modules_kit="$library_root"; modules_tag="$library_tag"; modules_describe="$library_describe"; modules_ident="$library_ident"
# (said once, though a script sources this file in more than one shell: the checks do)
if [ -n "${CL_KIT_LOCAL:-}" ] && [ -z "${CL_KIT_LOCAL_SAID:-}" ]; then echo "cl_kit: LOCAL $modules_kit $modules_describe" >&2; export CL_KIT_LOCAL_SAID=1; fi
# (a tag from before 2.0 has none of what the app imports: said here, in words, not as a page of missing modules)
[ -d "$modules_kit/Direct" ] \
  || { echo "cl_kit ($modules_ident) is older than 2.0, which this app needs: vendor a 2.0 tag (scripts/vendor.sh kit <tag>), or point CL_KIT_LOCAL at a checkout of it" >&2; return 1; }
kit_root="$modules_kit"
. "$modules_kit/scripts/modules.sh"

library_folder cl_ui "${CL_UI_LOCAL:-}" "$repo/Vendor/CL_UI" ui || return 1
ui_root="$library_root"; ui_tag="$library_tag"; ui_describe="$library_describe"; ui_ident="$library_ident"
if [ -n "${CL_UI_LOCAL:-}" ] && [ -z "${CL_UI_LOCAL_SAID:-}" ]; then echo "cl_ui: LOCAL $ui_root $ui_describe" >&2; export CL_UI_LOCAL_SAID=1; fi
[ -d "$ui_root/Sources/CLUITokens" ] && [ -d "$ui_root/Sources/CLUI" ] \
  || { echo "cl_ui ($ui_ident) is older than 2.0, which this app needs: vendor a 2.0 tag (scripts/vendor.sh ui <tag>), or point CL_UI_LOCAL at a checkout of it" >&2; return 1; }
. "$ui_root/scripts/modules.sh"

modules_link() { kit_link "$1"; }
privacy_link() { kit_privacy_link "$1"; }
menurows_link() { kit_menurows_link "$1"; }
module_sources() { kit_sources "$@"; }
app_link() { kit_menurows_link "$1"; kit_privacy_link "$1"; kit_direct_link "$1" "$2"; kit_link "$1"; }
ui_views_link() { printf '%s\n' -I "$1" -L "$1" -lCLUI -lCLUITokens -framework AppKit -framework SwiftUI; }

# ---- content stamps

# module_stamp STAMP OUT FLAGS [DEP...] < sources (one path per line): the stamp a build with these inputs gets. DEP: the
# name of a stamp in OUT, or else in the folder $module_from names, whose module this one imports (its stamp counts, so a change below
# rebuilds what's above).
# The recipe counts too: the target, and this file, the kit's modules.sh and cl_ui's as they are (an edit to any rebuilds every
# module, so a changed recipe never leaves modules that look fresh).
modules_swiftc_version=""
modules_recipe=""
module_stamp() {
  local name="$1" out="$2" flags="$3"; shift 3
  [ -n "$modules_swiftc_version" ] || modules_swiftc_version="$(swiftc --version 2>&1)"
  [ -n "$modules_recipe" ] || modules_recipe="target $kit_target app $(shasum -a 256 < "$repo/scripts/modules.sh" | cut -d' ' -f1) kit $(shasum -a 256 < "$modules_kit/scripts/modules.sh" | cut -d' ' -f1) ui $(shasum -a 256 < "$ui_root/scripts/modules.sh" | cut -d' ' -f1)"
  {
    printf 'module %s\nflags %s %s\nswiftc %s\n' "$name" "$flags" "$modules_recipe" "$modules_swiftc_version"
    local d; for d in "$@"; do printf 'imports %s %s\n' "$d" "$(cat "$out/$d.stamp" 2>/dev/null || cat "${module_from:-$out}/$d.stamp" 2>/dev/null)"; done
    local f; sort | while IFS= read -r f; do
      [ -n "$f" ] && printf 'source %s %s\n' "${f#"$repo"/}" "$(shasum -a 256 < "$f" | cut -d' ' -f1)"
    done
  } | shasum -a 256 | cut -d' ' -f1
}

# module_fresh STAMP OUT VALUE OUTPUT...: OUT/STAMP.stamp holds VALUE and every OUTPUT (a name in OUT) is there
module_fresh() {
  local name="$1" out="$2" value="$3"; shift 3
  [ "$(cat "$out/$name.stamp" 2>/dev/null)" = "$value" ] || return 1
  local f; for f in "$@"; do [ -e "$out/$f" ] || return 1; done
}

# ---- the kit's modules, stamped (its recipe, kit_build & co, untouched)

build_modules() {
  local out="$1"; shift
  local s m f=(); s="$( { for m in Core SafeFS Run Auth Hooks Net Lifecycle; do kit_sources "$m"; done; } | module_stamp kit "$out" "$modules_ident $*")"
  for m in ProfileCore SafeFS Runs ClaudeAuth ClaudeHooks SafeNet AppLifecycle; do f+=("lib$m.a" "$m.swiftmodule"); done
  if module_fresh kit "$out" "$s" "${f[@]}"; then
    echo "  ProfileCore, SafeFS, Runs, ClaudeAuth, ClaudeHooks, SafeNet, AppLifecycle: unchanged, skipped"; return 0
  fi
  mkdir -p "$out"; rm -f "$out/kit.stamp"
  kit_build "$out" "$@" || return 1
  printf '%s\n' "$s" > "$out/kit.stamp"
}

# (compiled against the kit's own copies of agent-usage's headers, which count as sources; scripts/agent-usage.sh checks that the
# library an app links has the same ones)
build_direct() {
  local out="$1"; shift
  local s; s="$( { kit_sources Exchange; kit_sources Direct; ls "$kit_root"/CAgentUsageV2/* "$kit_root"/CAgentUsageDirect/*; } \
    | module_stamp direct "$out" "$modules_ident $*" kit)"
  if module_fresh direct "$out" "$s" libAgentUsageExchange.a libAgentUsageDirect.a AgentUsageExchange.swiftmodule AgentUsageDirect.swiftmodule CAgentUsageV2 CAgentUsageDirect; then
    echo "  AgentUsageExchange, AgentUsageDirect: unchanged, skipped"; return 0
  fi
  rm -f "$out/direct.stamp"
  kit_build_exchange "$out" "$@" && kit_build_direct "$out" "$@" || return 1
  printf '%s\n' "$s" > "$out/direct.stamp"
}

build_privacy() {
  local out="$1"; shift
  local s; s="$(kit_sources Privacy | module_stamp privacy "$out" "$modules_ident $*")"
  if module_fresh privacy "$out" "$s" libAddressPrivacy.a AddressPrivacy.swiftmodule; then
    echo "  AddressPrivacy: unchanged, skipped"; return 0
  fi
  mkdir -p "$out"; rm -f "$out/privacy.stamp"
  kit_build_privacy "$out" "$@" || return 1
  printf '%s\n' "$s" > "$out/privacy.stamp"
}

build_menurows() {
  local out="$1"; shift
  local s; s="$(kit_sources MenuRows | module_stamp menurows "$out" "$modules_ident $*" privacy)"
  if module_fresh menurows "$out" "$s" libMenuRows.a MenuRows.swiftmodule; then
    echo "  MenuRows: unchanged, skipped"; return 0
  fi
  rm -f "$out/menurows.stamp"
  kit_build_menurows "$out" "$@" || return 1
  printf '%s\n' "$s" > "$out/menurows.stamp"
}

# ---- cl_ui, the look, stamped (built with its own recipe's pieces; its lint runs first)

# The stamp counts where cl_ui comes from (ui_ident: the tag, or the worktree's path, commit and describe) and the flags; the
# sources and cl_ui's modules.sh count through module_stamp. It imports nothing of ours, so it depends on no other stamp.
# (The recipe's ui_build still gives the views the name cl_ui; here they have their package name, CLUI, and cl_ui is what re-exports it,
# as in the library's Package.swift.)
build_ui() {
  local out="$1"; shift
  local s m f=(); s="$( { ui_sources; echo "$ui_root/Sources/cl_ui/cl_ui.swift"; } | module_stamp cl_ui "$out" "ui $ui_ident $*")"
  for m in CLUITokens CLUI cl_ui; do f+=("lib$m.a" "$m.swiftmodule"); done
  if module_fresh cl_ui "$out" "$s" "${f[@]}"; then
    echo "  CLUITokens, CLUI, cl_ui: unchanged, skipped"; return 0
  fi
  mkdir -p "$out"; rm -f "$out/cl_ui.stamp"
  ui_lint || return 1
  for m in CLUITokens CLUI cl_ui; do _ui_module "$m" "$m" "$out" "$@" || return 1; done
  printf '%s\n' "$s" > "$out/cl_ui.stamp"
}

# ---- cl_audit's own modules (Modules/<name>/)

# For size, each as a whole: the app comes out some 3.5 MB (a fifth) smaller than with -O. The kit's modules and cl_ui stay -O and file by
# file, their libraries' own recipe. A library compiled as a whole is one object, and a program that needs any of it takes all of it: right for
# the app, which draws every screen, and four times too much for the widget, which draws one. So the widget links a copy of its own, file by
# file (build_widget_modules).
ship_flags=(-Osize -wmo)

# The order they're built in: each may import only those before it (and the kit's, and cl_ui). A Modules/<name>/ not named
# here fails the build until it's added, with its rules in module_rules. (cl_ui is no Modules/ folder since it has its own
# repository: a Modules/cl_ui/ would fail the build here.)
module_order=(audit_ui)

# module_rules NAME: sets module_imports (what NAME may import), module_deny (an extended regex no source line may match,
# comments left out) and module_flags (flags of its own); fails for a module with no rules (docs: the shared UI design, §1b).
module_rules() {
  local plumbing='UserDefaults|@AppStorage|FileManager|(^|[^A-Za-z_.])Process[ (.]|NSWorkspace|DistributedNotificationCenter'
  case "$1" in
    audit_ui)
      # screens: draw values and call closures; never Runs or ClaudeAuth, no app state, no panels, no background work, no
      # singletons but the kit's own views' (BlurredAddress observing AddressPrivacy)
      module_imports="SwiftUI AppKit Foundation Charts CLUI CLUITokens ProfileCore AddressPrivacy MenuRows"
      module_deny="$plumbing|NSOpenPanel|NSSavePanel|DispatchQueue\\.global|\\.shared([^A-Za-z_]|$)"
      module_flags=() ;;
    *) echo "module_rules: no rules for module $1: add them (and the module to module_order) in scripts/modules.sh" >&2; return 1 ;;
  esac
}

# The stamp of a kit or local module NAME imports, by its import name (none for the system's).
module_dep_stamp() {
  case "$1" in
    ProfileCore|SafeFS|Runs|ClaudeAuth|ClaudeHooks|SafeNet|AppLifecycle) echo kit ;;
    AgentUsageExchange|AgentUsageDirect) echo direct ;;
    CLUITokens|CLUI|cl_ui) echo cl_ui ;;
    AddressPrivacy) echo privacy ;;
    MenuRows) echo menurows ;;
    SwiftUI|AppKit|Foundation|Charts) ;;
    *) echo "$1" ;;
  esac
}

module_lint() {
  local name="$1" dir="$2" bad=0 f line mod
  module_rules "$name" || return 1
  for f in "$dir"/*.swift; do
    [ -e "$f" ] || continue
    while IFS= read -r line; do
      mod="$(printf '%s\n' "$line" | sed -E 's/^[[:space:]]*(@testable[[:space:]]+)?import[[:space:]]+(class |struct |enum |protocol |func |var |let |typealias )?([A-Za-z_][A-Za-z0-9_]*).*/\3/')"
      case " $module_imports " in *" $mod "*) ;; *) echo "$name: ${f#"$repo"/} imports $mod, which $name may not" >&2; bad=1 ;; esac
    done < <(grep -E '^[[:space:]]*(@testable[[:space:]]+)?import[[:space:]]' "$f")
    # comments left out, whole-line and trailing ("// …" to the line's end; a "//" inside a string cuts it short too, which
    # only ever hides a match)
    if sed -E 's|//.*$||' "$f" | grep -nE "$module_deny" >/dev/null; then
      sed -E 's|//.*$||' "$f" | grep -nE "$module_deny" | sed "s|^|$name: ${f#"$repo"/}:|" | head -20 >&2
      bad=1
    fi
  done
  [ "$bad" = 0 ] || { echo "$name: the lint failed (scripts/modules.sh, module_rules)" >&2; return 1; }
}

build_module() {
  local name="$1" dir="$2" out="$3" from="${module_from:-$3}"; shift 3
  local srcs=() f deps=() d find=(-I "$out")
  [ "$from" = "$out" ] || find+=(-I "$from")      # (a module built into OUT too before the one of that name in the other folder)
  for f in "$dir"/*.swift; do [ -e "$f" ] && srcs+=("$f"); done
  [ "${#srcs[@]}" -gt 0 ] || { echo "build_module: no sources in $dir" >&2; return 1; }
  module_lint "$name" "$dir" || return 1
  for d in $module_imports; do d="$(module_dep_stamp "$d")"; [ -n "$d" ] && deps+=("$d"); done
  local s; s="$(printf '%s\n' "${srcs[@]}" | module_stamp "$name" "$out" "${module_flags[*]-} $*" ${deps[@]+"${deps[@]}"})"
  if module_fresh "$name" "$out" "$s" "lib$name.a" "$name.swiftmodule"; then
    echo "  $name: unchanged, skipped"; return 0
  fi
  mkdir -p "$out"; rm -f "$out/$name.stamp" "$out/lib$name.a"
  swiftc -swift-version 6 -parse-as-library -target "$kit_target" ${module_flags[@]+"${module_flags[@]}"} "$@" \
    -module-name "$name" "${find[@]}" -emit-module -emit-module-path "$out/$name.swiftmodule" \
    -emit-library -static -o "$out/lib$name.a" "${srcs[@]}" || return 1
  printf '%s\n' "$s" > "$out/$name.stamp"
}

# The Modules/<name>/ folders with sources, in module_order; fails for one not in it.
local_modules() {
  local d n k known
  for d in "$repo"/Modules/*/; do
    [ -d "$d" ] || continue
    n="$(basename "$d")"; known=0
    for k in "${module_order[@]}"; do [ "$k" = "$n" ] && known=1; done
    [ "$known" = 1 ] || { echo "Modules/$n: not in module_order (scripts/modules.sh)" >&2; return 1; }
  done
  for n in "${module_order[@]}"; do
    compgen -G "$repo/Modules/$n/*.swift" >/dev/null && echo "$n"
  done
  return 0
}

# drop_gone_modules OUT NAME...: a module OUT still holds whose Modules/<name>/ is gone (none of NAME...): its stamp and library go too, so
# nothing compiles against what's left of it (cl_ui is no folder of Modules/ but build_ui's, and stays)
drop_gone_modules() {
  local out="$1" n st; shift
  for st in "$out"/*.stamp; do
    [ -e "$st" ] || continue
    n="$(basename "$st" .stamp)"
    case " kit direct privacy menurows cl_ui $* " in *" $n "*) continue ;; esac
    echo "  $n: no longer in Modules/, removed"
    rm -rf "$out/$n.stamp" "$out/lib$n.a" "$out/$n.swiftmodule" "$out/$n.swiftdoc" "$out/$n.swiftsourceinfo" "$out/$n.abi.json"
  done
}

build_local_modules() {
  local out="$1"; shift
  local names n a flags=()
  for a in "$@"; do if [ "$a" = -O ]; then flags+=("${ship_flags[@]}"); else flags+=("$a"); fi; done
  names="$(local_modules)" || return 1
  drop_gone_modules "$out" $names
  for n in $names; do
    echo "compiling ${n}…"      # (braces: bash 3.2 under a UTF-8 locale reads "$n…" as one variable name, and set -u fails)
    build_module "$n" "$repo/Modules/$n" "$out" ${flags[@]+"${flags[@]}"} || return 1
  done
}

# (after build_local_modules into the same OUT: the libraries' modules they import are there, cl_audit's own beside them in OUT/widget)
build_widget_modules() {
  local out="$1" module_from="$1"; shift
  local names n
  names="$(local_modules)" || return 1
  drop_gone_modules "$out/widget" $names
  for n in $names; do
    echo "compiling $n for the widget…"
    build_module "$n" "$repo/Modules/$n" "$out/widget" "$@" || return 1
  done
}

widget_modules_link() { printf '%s\n' -I "$1/widget" -L "$1/widget"; local_modules_link "$1"; }

local_modules_link() {
  local names n list=()
  names="$(local_modules)" || return 1
  for n in $names; do list=("$n" ${list[@]+"${list[@]}"}); done      # a module before the ones it imports
  printf '%s\n' -I "$1" -L "$1"
  for n in ${list[@]+"${list[@]}"}; do printf '%s\n' "-l$n"; done
  ui_views_link "$1"      # cl_ui's views and tokens after them: they import those (they come with AppKit and SwiftUI)
}
