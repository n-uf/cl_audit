# Sourced by build.sh and the check scripts (needs $repo): the shared modules cl_audit compiles from source, ProfileCore <- Runs
# <- ClaudeAuth (with ClaudeSignIn; the Keychain read is cl_audit's own, Sources/Keychain.swift), and AddressPrivacy (how an
# account address is hidden on screen: Privacy/, standalone) with MenuRows over it (MenuRows/: a menu's account row), from the
# tagged release of n-uf/cl_kit vendored in Vendor/cl_kit-<tag>/ (Vendor/CL_KIT names it;
# scripts/vendor.sh copies a tag). The build recipe is cl_kit's own (its scripts/modules.sh); this file only points it at the
# vendored copy.
#
#   build_modules OUT [swiftc flags...]                        builds the three into OUT
#   build_privacy OUT [swiftc flags...]                        builds AddressPrivacy into OUT (the app links it)
#   modules_link OUT                                           prints the flags that link the three
#   privacy_link OUT                                           prints the flags that link AddressPrivacy (with its frameworks)
#   build_menurows OUT [swiftc flags...]                       builds MenuRows (MenuRows/: the menu bar menu's account rows)
#                                                              into OUT, after build_modules and build_privacy into it
#   menurows_link OUT                                          prints the flags that link MenuRows: put them before
#                                                              privacy_link's
#   module_sources Core|Run|Auth|Privacy|MenuRows [left-out names...]   a module's vendored sources, one path per line
#   modules_kit, modules_tag                                   the vendored copy's folder and its tag
#
# cl_audit's own internal modules (Modules/<name>/*.swift; today cl_ui, the look), each built by one generic recipe:
#
#   build_module NAME SRCDIR OUT [swiftc flags...]             lints SRCDIR (module_lint), then builds NAME into OUT as a
#                                                              static library and its .swiftmodule (OUT must hold what it
#                                                              imports)
#   build_local_modules OUT [swiftc flags...]                  builds every Modules/<name>/ in module_order into OUT, after
#                                                              the kit's three, AddressPrivacy and MenuRows; removes what
#                                                              OUT still holds of a module whose folder is gone
#   local_modules_link OUT                                     prints the flags that link them, one per line, a module
#                                                              before the ones it imports: put them before the kit's
#   module_lint NAME SRCDIR                                    what NAME may import and must not contain (module_rules)
#
# Every module, the kit's included, is skipped when nothing it's built from changed: a content stamp (module_stamp: a hash
# of its sorted sources, its flags, the recipe (the target, this file and the kit's modules.sh), `swiftc --version` and the
# stamps of the modules it imports) is kept in OUT/<stamp>.stamp and compared first. The kit's own recipe isn't changed:
# the stamps wrap it from here. `build.sh --clean` and `Checks/run.sh --clean` remove the module folders first.

[ -f "$repo/Vendor/CL_KIT" ] || { echo "no Vendor/CL_KIT: run scripts/vendor.sh <tag>" >&2; return 1; }
read -r modules_tag _ < "$repo/Vendor/CL_KIT"
modules_kit="$repo/Vendor/cl_kit-$modules_tag"
[ -f "$modules_kit/scripts/modules.sh" ] || { echo "no $modules_kit: run scripts/vendor.sh $modules_tag" >&2; return 1; }
kit_root="$modules_kit"
. "$modules_kit/scripts/modules.sh"

modules_link() { kit_link "$1"; }
privacy_link() { kit_privacy_link "$1"; }
menurows_link() { kit_menurows_link "$1"; }
module_sources() { kit_sources "$@"; }

# ---- content stamps

# module_stamp STAMP OUT FLAGS [DEP...] < sources (one path per line): the stamp a build with these inputs gets. DEP: the
# name of a stamp in OUT whose module this one imports (its stamp counts, so a change below rebuilds what's above).
# The recipe counts too: the target, and this file and the kit's modules.sh as they are (an edit to either rebuilds every
# module, so a changed recipe never leaves modules that look fresh).
modules_swiftc_version=""
modules_recipe=""
module_stamp() {
  local name="$1" out="$2" flags="$3"; shift 3
  [ -n "$modules_swiftc_version" ] || modules_swiftc_version="$(swiftc --version 2>&1)"
  [ -n "$modules_recipe" ] || modules_recipe="target $kit_target app $(shasum -a 256 < "$repo/scripts/modules.sh" | cut -d' ' -f1) kit $(shasum -a 256 < "$modules_kit/scripts/modules.sh" | cut -d' ' -f1)"
  {
    printf 'module %s\nflags %s %s\nswiftc %s\n' "$name" "$flags" "$modules_recipe" "$modules_swiftc_version"
    local d; for d in "$@"; do printf 'imports %s %s\n' "$d" "$(cat "$out/$d.stamp" 2>/dev/null)"; done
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
  local s; s="$( { kit_sources Core; kit_sources Run; kit_sources Auth; } | module_stamp kit "$out" "$*")"
  if module_fresh kit "$out" "$s" libProfileCore.a libRuns.a libClaudeAuth.a ProfileCore.swiftmodule Runs.swiftmodule ClaudeAuth.swiftmodule; then
    echo "  ProfileCore, Runs, ClaudeAuth: unchanged, skipped"; return 0
  fi
  mkdir -p "$out"; rm -f "$out/kit.stamp"
  kit_build "$out" "$@" || return 1
  printf '%s\n' "$s" > "$out/kit.stamp"
}

build_privacy() {
  local out="$1"; shift
  local s; s="$(kit_sources Privacy | module_stamp privacy "$out" "$*")"
  if module_fresh privacy "$out" "$s" libAddressPrivacy.a AddressPrivacy.swiftmodule; then
    echo "  AddressPrivacy: unchanged, skipped"; return 0
  fi
  mkdir -p "$out"; rm -f "$out/privacy.stamp"
  kit_build_privacy "$out" "$@" || return 1
  printf '%s\n' "$s" > "$out/privacy.stamp"
}

build_menurows() {
  local out="$1"; shift
  local s; s="$(kit_sources MenuRows | module_stamp menurows "$out" "$*" privacy)"
  if module_fresh menurows "$out" "$s" libMenuRows.a MenuRows.swiftmodule; then
    echo "  MenuRows: unchanged, skipped"; return 0
  fi
  rm -f "$out/menurows.stamp"
  kit_build_menurows "$out" "$@" || return 1
  printf '%s\n' "$s" > "$out/menurows.stamp"
}

# ---- cl_audit's own modules (Modules/<name>/)

# The order they're built in: each may import only those before it (and the kit's). A Modules/<name>/ not named here
# fails the build until it's added, with its rules in module_rules.
module_order=(cl_ui audit_ui)

# module_rules NAME: sets module_imports (what NAME may import), module_deny (an extended regex no source line may match,
# comments left out) and module_flags (flags of its own); fails for a module with no rules (docs: the shared UI design, §1b).
module_rules() {
  local plumbing='UserDefaults|@AppStorage|FileManager|(^|[^A-Za-z_.])Process[ (.]|NSWorkspace|DistributedNotificationCenter'
  case "$1" in
    cl_ui)
      # the look only: SwiftUI and AppKit, no kit or app module, no app state, no logging, no check flags, no app words
      module_imports="SwiftUI AppKit Foundation"
      module_deny="$plumbing|(^|[^A-Za-z_])NSApp([^A-Za-z_]|$)|NSLog|os_log|Logger\\(|^[[:space:]]*#if[[:space:]].*(CL_AUDIT|CL_QUICK|STAGE3)|cl_audit|cl_quick|UsageDock"
      module_flags=(-application-extension) ;;
    audit_ui)
      # screens: draw values and call closures; never Runs or ClaudeAuth, no app state, no panels, no background work, no
      # singletons but the kit's own views' (BlurredAddress observing AddressPrivacy)
      module_imports="SwiftUI AppKit Foundation Charts cl_ui ProfileCore AddressPrivacy MenuRows"
      module_deny="$plumbing|NSOpenPanel|NSSavePanel|DispatchQueue\\.global|\\.shared([^A-Za-z_]|$)"
      module_flags=() ;;
    *) echo "module_rules: no rules for module $1: add them (and the module to module_order) in scripts/modules.sh" >&2; return 1 ;;
  esac
}

# The stamp of a kit or local module NAME imports, by its import name (none for the system's).
module_dep_stamp() {
  case "$1" in
    ProfileCore|Runs|ClaudeAuth) echo kit ;;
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
  local name="$1" dir="$2" out="$3"; shift 3
  local srcs=() f deps=() d
  for f in "$dir"/*.swift; do [ -e "$f" ] && srcs+=("$f"); done
  [ "${#srcs[@]}" -gt 0 ] || { echo "build_module: no sources in $dir" >&2; return 1; }
  module_lint "$name" "$dir" || return 1
  for d in $module_imports; do d="$(module_dep_stamp "$d")"; [ -n "$d" ] && deps+=("$d"); done
  local s; s="$(printf '%s\n' "${srcs[@]}" | module_stamp "$name" "$out" "${module_flags[*]-} $*" ${deps[@]+"${deps[@]}"})"
  if module_fresh "$name" "$out" "$s" "lib$name.a" "$name.swiftmodule"; then
    echo "  $name: unchanged, skipped"; return 0
  fi
  mkdir -p "$out"; rm -f "$out/$name.stamp" "$out/lib$name.a"
  swiftc -swift-version 5 -parse-as-library -target "$kit_target" ${module_flags[@]+"${module_flags[@]}"} "$@" \
    -module-name "$name" -I "$out" -emit-module -emit-module-path "$out/$name.swiftmodule" \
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

build_local_modules() {
  local out="$1"; shift
  local names n st
  names="$(local_modules)" || return 1
  # a module whose Modules/<name>/ is gone: its stamp and library go too, so nothing compiles against what's left of it
  for st in "$out"/*.stamp; do
    [ -e "$st" ] || continue
    n="$(basename "$st" .stamp)"
    case " kit privacy menurows $(echo $names) " in *" $n "*) continue ;; esac
    echo "  $n: no longer in Modules/, removed"
    rm -rf "$out/$n.stamp" "$out/lib$n.a" "$out/$n.swiftmodule" "$out/$n.swiftdoc" "$out/$n.swiftsourceinfo" "$out/$n.abi.json"
  done
  for n in $names; do
    echo "compiling $n…"
    build_module "$n" "$repo/Modules/$n" "$out" "$@" || return 1
  done
}

local_modules_link() {
  local names n list=()
  names="$(local_modules)" || return 1
  for n in $names; do list=("$n" ${list[@]+"${list[@]}"}); done      # a module before the ones it imports
  [ "${#list[@]}" -gt 0 ] || return 0
  printf '%s\n' -I "$1" -L "$1"
  for n in "${list[@]}"; do printf '%s\n' "-l$n"; done
}
