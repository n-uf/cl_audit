#!/usr/bin/env bash
# The UI guard's checks (scripts/ui-guard.sh, the module lint): the real tree passes; in a temporary copy a planted
# SwiftUI view, a planted AppKit view, a planted extension conformance, and a new file that imports SwiftUI each fail with
# the plain message; --update-baseline never adds the planted entries; a type removed from the copy drops off by
# --update-baseline and the copy passes again; and the UI module's import lint refuses a planted UserDefaults, FileManager,
# `.shared`, `import Runs` and an unlisted import, and accepts the real module. No compile, no app, nothing outside build/.
#   Checks/uiguard.sh
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/.." && pwd)"
work="$repo/build/checks/uiguard-work"
. "$repo/scripts/ui-module.sh"        # ui_module_name, ui_module_dir: the message names them
mkdir -p "$repo/build/checks"
fails=0
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }

fresh() {   # a copy of what the guard reads: Sources/, the baseline and the scripts
  rm -rf "$work"; mkdir -p "$work/scripts"
  cp -R "$repo/Sources" "$work/Sources"
  cp "$repo"/scripts/ui-guard.sh "$repo"/scripts/ui-module.sh "$repo"/scripts/ui-legacy.txt "$repo"/scripts/swift-scan.awk "$work/scripts/"
}
guard() { "$work/scripts/ui-guard.sh" --root "$work" "$@"; }
# the legacy file the checks plant in and take away, and one of its view types: the baseline's first file with two or more (the
# list shrinks as views move to the module, so no file is named here)
read -r old_file old_type < <(awk '$1 == "type" { if (++n[$2] == 1) first[$2] = $3; else { print $2, first[$2]; exit } }' "$repo/scripts/ui-legacy.txt")
if [ -z "${old_type:-}" ]; then echo "FAIL the baseline has no file with two view types to try the guard on"; exit 1; fi

# 1. the real tree passes
if "$repo/scripts/ui-guard.sh" > "$work.real.txt" 2>&1; then pass "the real tree passes ($(cat "$work.real.txt"))"; else fail "the real tree fails the guard: $(cat "$work.real.txt")"; fi
rm -f "$work.real.txt"

# 2. a planted SwiftUI view in a new file
fresh
cat > "$work/Sources/PlantedView.swift" <<'EOF'
import SwiftUI
struct PlantedBadge: View { var body: some View { Text("x") } }
EOF
out="$(guard 2>&1)"; rc=$?
if [ "$rc" != 0 ] && grep -q "New UI goes in $ui_module_dir/ (module $ui_module_name), not Sources/. See CLAUDE.md." <<< "$out" && grep -q PlantedBadge <<< "$out"; then
  pass "a planted SwiftUI view in a new file fails with the message"; else fail "planted SwiftUI view: rc=$rc out=$out"; fi

# 3. a planted SwiftUI view in a legacy file, and a planted AppKit view and panel
fresh
cat >> "$work/$old_file" <<'EOF'

struct PlantedRow: View { var body: some View { Text("y") } }
final class PlantedNSView: NSView {}
class PlantedPanel: NSPanel {}
extension Int: View { public var body: some View { Text("z") } }
public struct PlantedGeneric<Content: View>: View { let c: Content; public var body: some View { c } }
EOF
out="$(guard 2>&1)"; rc=$?
ok=1; for t in PlantedRow PlantedNSView PlantedPanel Int PlantedGeneric; do grep -q "view type $t " <<< "$out" || { ok=0; echo "  missed $t"; }; done
if [ "$rc" != 0 ] && [ "$ok" = 1 ]; then pass "planted views in a legacy file (SwiftUI, NSView, NSPanel, an extension, a generic) all fail"; else fail "planted legacy-file views: rc=$rc out=$out"; fi

# 4. a delegate and a plain class are not views
fresh
cat >> "$work/$old_file" <<'EOF'

final class PlantedModel: ObservableObject {}
final class PlantedDelegate: NSObject, NSWindowDelegate, NSTextViewDelegate {}
enum PlantedEnum: String { case a }
EOF
if guard > /dev/null 2>&1; then pass "a model, a delegate and an enum are not view types"; else fail "the guard flagged a non-view type"; fi

# 5. a new file that imports SwiftUI but declares no view
fresh
printf 'import SwiftUI\nlet plantedValue = 1\n' > "$work/Sources/PlantedImport.swift"
out="$(guard 2>&1)"; rc=$?
if [ "$rc" != 0 ] && grep -q "PlantedImport.swift imports SwiftUI" <<< "$out"; then pass "a new file importing SwiftUI fails"; else fail "new SwiftUI import: rc=$rc out=$out"; fi

# 6. --update-baseline never adds
fresh
cp "$work/scripts/ui-legacy.txt" "$work/before.txt"
printf 'import SwiftUI\nstruct PlantedAgain: View { var body: some View { Text("x") } }\n' > "$work/Sources/PlantedAgain.swift"
guard --update-baseline > /dev/null 2>&1; rc=$?
if [ "$rc" != 0 ] && cmp -s "$work/before.txt" "$work/scripts/ui-legacy.txt" && ! grep -q PlantedAgain "$work/scripts/ui-legacy.txt"; then
  pass "--update-baseline adds nothing and the planted view still fails"; else fail "--update-baseline added or passed: rc=$rc"; fi

# 7. a type removed from Sources/ leaves a stale baseline entry, which fails (a freed slot) until --update-baseline drops it;
#    then the same name added again is new and fails
fresh
rm "$work/$old_file"
out="$(guard 2>&1)"; rc=$?
if [ "$rc" != 0 ] && grep -q "no longer in Sources/: run scripts/ui-guard.sh --update-baseline" <<< "$out" && grep -q "$old_type" <<< "$out"; then
  pass "a baseline entry that is gone from Sources/ fails, naming --update-baseline"; else fail "a stale entry passed or lacks the message: rc=$rc out=$out"; fi
guard --update-baseline > "$work/update.txt" 2>&1; rc=$?
if [ "$rc" = 0 ] && ! grep -qF "$old_file" "$work/scripts/ui-legacy.txt" && grep -q "$old_type" "$work/update.txt"; then
  pass "--update-baseline drops the removed file's entries"; else fail "--update-baseline did not drop $old_type: rc=$rc $(cat "$work/update.txt")"; fi
if guard > /dev/null 2>&1; then pass "the shrunk baseline passes"; else fail "the shrunk baseline fails"; fi
printf 'import SwiftUI\nstruct %s: View { var body: some View { Text("x") } }\n' "$old_type" > "$work/$old_file"
out="$(guard 2>&1)"; rc=$?
if [ "$rc" != 0 ] && grep -q "view type $old_type in $old_file" <<< "$out"; then
  pass "a freed name added again fails (the slot is gone with the entry)"; else fail "a re-added name passed: rc=$rc out=$out"; fi
# and the freed slot itself: the type is deleted but its entry stays, a new view takes the name: the stale entry alone fails
fresh
printf 'import SwiftUI\nstruct %s: View { var body: some View { Text("new") } }\n' "$old_type" > "$work/$old_file"
out="$(guard 2>&1)"; rc=$?
if [ "$rc" != 0 ] && grep -q "no longer in Sources/" <<< "$out"; then
  pass "a stale entry cannot be reused by a new view: the guard fails on the stale entries first"; else fail "a stale slot was reused: rc=$rc out=$out"; fi

# 7b. the baseline never has a line the main branch's copy has not (a hand-added line is a way in)
grown() { # FILE REFFILE: the lines (no comments) of FILE that REFFILE lacks
  comm -23 <(grep -v '^[[:space:]]*#' "$1" | grep -v '^[[:space:]]*$' | sort -u) <(grep -v '^[[:space:]]*#' "$2" | grep -v '^[[:space:]]*$' | sort -u)
}
fresh
cp "$work/scripts/ui-legacy.txt" "$work.standin.txt"
printf 'type %s PlantedByHand\n' "$old_file" >> "$work/scripts/ui-legacy.txt"
if [ -n "$(grown "$work/scripts/ui-legacy.txt" "$work.standin.txt")" ]; then pass "a hand-added baseline line is seen as growth over the reference copy"; else fail "a hand-added baseline line was not seen"; fi
fresh
if [ -z "$(grown "$work/scripts/ui-legacy.txt" "$work.standin.txt")" ]; then pass "an unchanged baseline is not growth"; else fail "an unchanged baseline reads as growth"; fi
printf 'type %s PlantedByHand\n' "$old_file" >> "$work/scripts/ui-legacy.txt"
if guard > /dev/null 2>&1; then fail "the guard accepted a baseline line for a type that is not in Sources/"; else pass "the guard fails on a hand-added baseline line (no such type in Sources/)"; fi
# the real baseline against main's copy at the merge-base (the guard itself does this on every build): this branch's own copy
# may only be smaller
ref="$(git -C "$repo" merge-base HEAD main 2> /dev/null || true)"
if [ -z "$ref" ]; then pass "baseline vs main: no main here, nothing to compare"
elif ! git -C "$repo" cat-file -e "$ref:scripts/ui-legacy.txt" 2> /dev/null; then pass "baseline vs the merge-base with main: main has no scripts/ui-legacy.txt yet (the branch that adds it), nothing to compare"
else
  git -C "$repo" show "$ref:scripts/ui-legacy.txt" > "$work.ref.txt"
  added="$(grown "$repo/scripts/ui-legacy.txt" "$work.ref.txt")"
  if [ -z "$added" ]; then pass "scripts/ui-legacy.txt has no line that main's copy at the merge-base lacks"; else fail "scripts/ui-legacy.txt has lines main lacks (the baseline only shrinks): $added"; fi
  rm -f "$work.ref.txt"
fi
# the build's own growth check: a git checkout of its own whose main has a baseline; a branch that adds a line fails, one that
# only drops a line passes (a scratch repo: Sources/ and the scripts of the real tree)
fresh
gr="$work.gitrepo"; rm -rf "$gr"; mkdir -p "$gr"
cp -R "$work/Sources" "$work/scripts" "$gr/"
git_() { git -C "$gr" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
gline="type $old_file $old_type"
grep -v -x -F "$gline" "$work/scripts/ui-legacy.txt" > "$gr/scripts/ui-legacy.txt"       # main's baseline lacks one line
git_ init -q -b main && git_ add -A && git_ commit -q -m main
git_ checkout -q -b feature && cp "$work/scripts/ui-legacy.txt" "$gr/scripts/ui-legacy.txt" && git_ commit -q -a -m grow
out="$("$gr/scripts/ui-guard.sh" 2>&1)"; rc=$?
if [ "$rc" != 0 ] && grep -q "has 1 lines that main's copy (at the merge-base) lacks" <<< "$out" && grep -q "$old_type" <<< "$out"; then
  pass "a baseline line that main's copy at the merge-base lacks fails the build, naming it"; else fail "a grown baseline was not caught: rc=$rc out=$out"; fi
rm -rf "$gr"; mkdir -p "$gr"                                    # the same tree with main's baseline equal to the branch's
cp -R "$work/Sources" "$work/scripts" "$gr/"
git_ init -q -b main && git_ add -A && git_ commit -q -m main && git_ checkout -q -b feature
out="$("$gr/scripts/ui-guard.sh" 2>&1)"; rc=$?
if [ "$rc" = 0 ]; then pass "a baseline equal to main's copy at the merge-base passes"; else fail "an unchanged baseline fails: rc=$rc out=$out"; fi
# a checkout as CI makes one, with origin/main and no main; one of a single commit, with the ref named; and a ref that isn't there
rm -rf "$gr"; mkdir -p "$gr"
cp -R "$work/Sources" "$work/scripts" "$gr/"
grep -v -x -F "$gline" "$work/scripts/ui-legacy.txt" > "$gr/scripts/ui-legacy.txt"
git_ init -q -b main && git_ add -A && git_ commit -q -m main && git_ update-ref refs/remotes/origin/main main
git_ checkout -q -b feature && git_ branch -q -D main && cp "$work/scripts/ui-legacy.txt" "$gr/scripts/ui-legacy.txt" && git_ commit -q -a -m grow
out="$("$gr/scripts/ui-guard.sh" 2>&1)"; rc=$?
if [ "$rc" != 0 ] && grep -q "lacks: the baseline only shrinks" <<< "$out"; then pass "no main here, but an origin/main: a grown baseline fails"; else fail "a grown baseline passed by origin/main: rc=$rc out=$out"; fi
git_ checkout -q --orphan alone && git_ commit -q -m alone
out="$("$gr/scripts/ui-guard.sh" 2>&1)"; rc=$?
named="$(UI_GUARD_MAIN=origin/main "$gr/scripts/ui-guard.sh" 2>&1)"; nrc=$?
if [ "$rc" = 0 ] && [ "$nrc" != 0 ] && grep -q "lacks: the baseline only shrinks" <<< "$named"; then
  pass "no merge-base: UI_GUARD_MAIN's own copy is what counts, and a grown baseline fails"; else fail "UI_GUARD_MAIN without a merge-base: rc=$rc nrc=$nrc out=$named"; fi
out="$(UI_GUARD_MAIN=no-such-ref "$gr/scripts/ui-guard.sh" 2>&1)"; rc=$?
if [ "$rc" != 0 ] && grep -q "can't be judged" <<< "$out"; then pass "a UI_GUARD_MAIN that isn't there fails, never skips"; else fail "a missing UI_GUARD_MAIN passed: rc=$rc out=$out"; fi
rm -rf "$gr"
# --list prints bare entries, never in the baseline's own form
bare="$("$repo/scripts/ui-guard.sh" --list)"
if [ -n "$bare" ] && ! grep -qE '^(type|file) ' <<< "$bare"; then pass "--list prints bare entries, which can't be pasted in as a baseline"; else fail "--list prints the baseline's form"; fi

# 7c. what the guard used to miss
fresh
cat > "$work/Sources/PlantedMisses.swift" <<'EOF'
import SwiftUI
final class PlantedBase: NSView {}
final class PlantedSub: PlantedBase {}
final class PlantedSub2: PlantedSub {}
struct PlantedWrapped:
    View { var body: some View { Text("x") } }
struct PlantedStyle: LabelStyle {}
struct PlantedLayout: Layout {}
protocol PlantedProto: View {}
struct PlantedConformer: PlantedProto { var body: some View { Text("x") } }
final class PlantedSlider: NSSlider {}
final class PlantedLayer: CAShapeLayer {}
package struct PlantedPackage: View { var body: some View { Text("x") } }
nonisolated struct PlantedNonisolated: View { var body: some View { Text("x") } }
struct PlantedAfterString: View { static let u = "http://x"; var body: some View { Text("x") } }
enum PlantedA { struct Item: View { var body: some View { Text("a") } } }
enum PlantedB { struct Item: View { var body: some View { Text("b") } } }
/* struct PlantedInBlock: View {} */
let plantedString = "struct PlantedInString: View {}"
struct PlantedNotAView: ShapeStyle {}
EOF
out="$(guard 2>&1)"; rc=$?
ok=1
for t in PlantedSub PlantedSub2 PlantedWrapped PlantedStyle PlantedLayout PlantedProto PlantedConformer PlantedSlider PlantedLayer PlantedPackage PlantedNonisolated PlantedAfterString 'Item' 'Item#2'; do
  grep -q "view type $t in Sources/PlantedMisses.swift" <<< "$out" || { ok=0; echo "  missed $t"; }
done
for t in PlantedInBlock PlantedInString PlantedNotAView; do grep -q "$t" <<< "$out" && { ok=0; echo "  wrongly flagged $t"; }; done
if [ "$rc" != 0 ] && [ "$ok" = 1 ]; then pass "the guard sees view-parent subclasses (to a fixed point), wrapped headers, *Style, Layout, a local view protocol and its conformers, NSSlider, CALayer, package/nonisolated, same-named nested types; it ignores comments and strings"
else fail "planted misses: rc=$rc ok=$ok out=$out"; fi
for form in 'import SwiftUI;' 'import struct SwiftUI.Text' '@_exported import SwiftUI'; do
  fresh
  printf '%s\nlet plantedValue = 1\n' "$form" > "$work/Sources/PlantedForm.swift"
  out="$(guard 2>&1)"; rc=$?
  if [ "$rc" != 0 ] && grep -q "PlantedForm.swift imports SwiftUI" <<< "$out"; then pass "a new file with \`$form\` fails"; else fail "SwiftUI import form not seen: $form (rc=$rc)"; fi
done
fresh
printf 'import AppKit\n// import SwiftUI in a comment\nlet plantedText = "import SwiftUI"\n' > "$work/Sources/PlantedQuiet.swift"
if guard > /dev/null 2>&1; then pass "AppKit alone, and SwiftUI named in a comment or a string, are no SwiftUI import"; else fail "a comment or string was read as an import"; fi

# 7c2. the parents the scanner reads: Foundation's FormatStyle is no view; an attribute or a composition in front of a view
#      parent, and the other SwiftUI and AppKit view parents, are
fresh
cat > "$work/Sources/PlantedFormat.swift" <<'EOF'
import Foundation
struct PlantedFormat: FormatStyle {
    func format(_ value: Int) -> String { "x" }
}
struct PlantedStyleNotView: ParseableFormatStyle, ShapeStyle {}
EOF
if guard > /dev/null 2>&1; then pass "a Foundation FormatStyle (and a ShapeStyle) is no view type"; else fail "a FormatStyle was read as a view type: $(guard 2>&1)"; fi
fresh
cat > "$work/Sources/PlantedParents.swift" <<'EOF'
import SwiftUI
struct PlantedActorView: @MainActor View { var body: some View { Text("x") } }
struct PlantedEquatableView: View & Equatable { var body: some View { Text("x") } }
struct PlantedSendable: Equatable & View { var body: some View { Text("x") } }
struct PlantedEffect: GeometryEffect { var animatableData: Double = 0; func effectValue(size: CGSize) -> ProjectionTransform { .init() } }
struct PlantedTransition: Transition { func body(content: Content, phase: TransitionPhase) -> some View { content } }
struct PlantedScene: Scene { var body: some Scene { WindowGroup { Text("x") } } }
struct PlantedCommands: Commands { var body: some Commands { EmptyCommands() } }
struct PlantedToolbar: ToolbarContent { var body: some ToolbarContent { ToolbarItem { Text("x") } } }
struct PlantedPreview: PreviewProvider { static var previews: some View { Text("x") } }
final class PlantedMenu: NSMenu {}
struct PlantedToggle: ToggleStyle { func makeBody(configuration: Configuration) -> some View { Text("x") } }
EOF
out="$(guard 2>&1)"; rc=$?
ok=1
for t in PlantedActorView PlantedEquatableView PlantedSendable PlantedEffect PlantedTransition PlantedScene PlantedCommands PlantedToolbar PlantedPreview PlantedMenu PlantedToggle; do
  grep -q "view type $t in Sources/PlantedParents.swift" <<< "$out" || { ok=0; echo "  missed $t"; }
done
if [ "$rc" != 0 ] && [ "$ok" = 1 ]; then pass "an attribute before a parent (@MainActor View), a composition (View & Equatable), GeometryEffect, Transition, Scene, Commands, ToolbarContent, PreviewProvider, NSMenu and a SwiftUI style are all view types"
else fail "planted parents: rc=$rc ok=$ok out=$out"; fi

# 7d. the module stamp (scripts/modules.sh, module_stamp): steady for the same inputs, different for another flag, another source,
#     or a changed stamp of a module it imports
stamps="$( repo="$repo"; . "$repo/scripts/modules.sh" >/dev/null 2>&1 || exit 1
  out="$work.stamps"; rm -rf "$out"; mkdir -p "$out/src"
  printf 'let a = 1\n' > "$out/src/A.swift"
  st() { printf '%s\n' "$out/src/A.swift" | module_stamp probe "$out" "$1" ${2:+"$2"}; }
  a="$(st -O)"; a2="$(st -O)"; b="$(st -Onone)"
  printf 'let a = 2\n' > "$out/src/A.swift"; c="$(st -O)"
  printf 'let a = 1\n' > "$out/src/A.swift"; printf 'one\n' > "$out/dep.stamp"; d1="$(st -O dep)"; printf 'two\n' > "$out/dep.stamp"; d2="$(st -O dep)"
  rm -rf "$out"
  echo "$a $a2 $b $c $d1 $d2" )"
set -- $stamps
if [ "$#" = 6 ] && [ "$1" = "$2" ] && [ "$1" != "$3" ] && [ "$1" != "$4" ] && [ "$5" != "$6" ] && [ "$1" != "$5" ]; then
  pass "the module stamp is steady, and changes with the flags, a source and a module below"; else fail "module stamp check: $stamps"; fi

# 8. the module's import lint (module_lint in scripts/modules.sh): the real module passes; each planted rule fails
lint() { ( repo="$repo"; . "$repo/scripts/modules.sh" >/dev/null 2>&1 || exit 1; module_lint "$ui_module_name" "$1" ); }
if lint "$repo/$ui_module_dir" > /dev/null 2>&1; then pass "the UI module passes its lint"; else fail "the real UI module fails its lint: $(lint "$repo/$ui_module_dir" 2>&1)"; fi
for rule in 'import Runs' 'import ClaudeAuth' 'import Combine' 'let d = UserDefaults.standard' '@AppStorage("k") var k = 1' 'let m = FileManager.default' \
            'let p = Process()' 'let w = NSWorkspace.shared' 'let n = DistributedNotificationCenter.default()' 'let o = NSOpenPanel()' \
            'let s = NSSavePanel()' 'let q = DispatchQueue.global()' 'let m = SettingsModel.shared' 'import struct Runs.Thing' 'let w = NSApplication.shared'; do
  rm -rf "$work/mod"; mkdir -p "$work/mod"
  printf 'import SwiftUI\n// import Runs in a comment is fine\n%s\n' "$rule" > "$work/mod/Planted.swift"
  if lint "$work/mod" > /dev/null 2>&1; then fail "the lint accepted: $rule"; else pass "the lint refuses: $rule"; fi
done
rm -rf "$work/mod"; mkdir -p "$work/mod"
cat > "$work/mod/Ok.swift" <<'EOS'
import SwiftUI
import AppKit
import Foundation
import Charts
import ProfileCore
import AddressPrivacy
import MenuRows
import struct SwiftUI.Text
// UserDefaults in a comment is fine
let ok = 1   // and FileManager after code
EOS
if lint "$work/mod" > /dev/null 2>&1; then pass "the lint accepts the allowed imports and words in line comments"; else fail "the lint refused allowed code: $(lint "$work/mod" 2>&1)"; fi

rm -rf "$work" "$work.standin.txt" "$work.stamps"
[ "$fails" = 0 ] && echo "uiguard: all passed" || echo "uiguard: $fails FAILED"
exit "$fails"
