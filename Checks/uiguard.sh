#!/usr/bin/env bash
# The UI guard's checks (scripts/ui-guard.sh, the module lint): the real tree passes with no view type and no SwiftUI file in
# Sources/ or Agent/; in a temporary copy each planted SwiftUI view, AppKit view, panel or menu, extension conformance and SwiftUI import
# fails with the plain message, whichever file it lands in; what is no view passes; a list of allowed views can't come back; the
# answer is the same whether or not main still has the old list; and the UI module's import lint refuses a planted UserDefaults,
# FileManager, `.shared`, `import Runs` and an unlisted import, and accepts the real module. No compile, no app, nothing outside
# build/.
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

fresh() {   # a copy of what the guard reads: Sources/, Agent/, the UI module and the scripts
  rm -rf "$work"; mkdir -p "$work/scripts" "$work/$(dirname "$ui_module_dir")"
  cp -R "$repo/Sources" "$work/Sources"
  cp -R "$repo/Agent" "$work/Agent"
  cp -R "$repo/$ui_module_dir" "$work/$ui_module_dir"
  cp "$repo"/scripts/ui-guard.sh "$repo"/scripts/ui-module.sh "$repo"/scripts/swift-scan.awk "$work/scripts/"
}
guard() { "$work/scripts/ui-guard.sh" --root "$work" "$@"; }
message="New UI goes in $ui_module_dir/ (module $ui_module_name), not Sources/ or Agent/. See CLAUDE.md."
# planted NAME FILE TYPE...: the guard fails with the message and names every TYPE in FILE
planted() {
  local name="$1" file="$2" out rc ok=1 t; shift 2
  out="$(guard 2>&1)"; rc=$?
  grep -qF "$message" <<< "$out" || { ok=0; echo "  no message"; }
  for t in "$@"; do grep -qxF "  view type $t in $file" <<< "$out" || { ok=0; echo "  missed $t"; }; done
  if [ "$rc" != 0 ] && [ "$ok" = 1 ]; then pass "$name"; else fail "$name: rc=$rc out=$out"; fi
}
# quiet NAME: the guard passes
quiet() { local out; if out="$(guard 2>&1)"; then pass "$1"; else fail "$1: $out"; fi; }
# an app file the checks plant in (any would do: none has a view)
app_file="Sources/Settings.swift"
[ -f "$repo/$app_file" ] || { echo "FAIL no $app_file to try the guard on"; exit 1; }
agent_file="Agent/AgentMain.swift"
[ -f "$repo/$agent_file" ] || { echo "FAIL no $agent_file to try the guard on"; exit 1; }

# 1. the real tree passes, and holds nothing
real="$("$repo/scripts/ui-guard.sh" 2>&1)"; rc=$?
if [ "$rc" = 0 ] && grep -qF "0 view types, 0 SwiftUI files" <<< "$real"; then pass "the real tree passes ($real)"; else fail "the real tree fails the guard: $real"; fi
if [ -z "$("$repo/scripts/ui-guard.sh" --list)" ]; then pass "--list prints nothing for the real tree"; else fail "--list: $("$repo/scripts/ui-guard.sh" --list)"; fi
if [ ! -e "$repo/scripts/ui-legacy.txt" ]; then pass "no list of allowed views (scripts/ui-legacy.txt is gone)"; else fail "scripts/ui-legacy.txt is still here"; fi
# (and the scanner does see views: the module's own, so that a reader that sees nothing can't pass for an empty Sources/)
n="$(awk -v mode=scan -f "$repo/scripts/swift-scan.awk" "$repo/$ui_module_dir"/*.swift | grep -c '^type ')"
if [ "$n" -gt 100 ]; then pass "the scanner sees the UI module's views ($n)"; else fail "the scanner sees only $n view types in $ui_module_dir"; fi

# 1b. fail closed: missing, unreadable, or 0-Swift-file directories never pass
fresh; rm -rf "${work:?}/Sources"
out="$(guard 2>&1)"; rc=$?
if [ "$rc" != 0 ] && grep -q "no Sources/" <<< "$out"; then pass "a missing Sources/ fails"; else fail "missing Sources/: rc=$rc out=$out"; fi
fresh; rm -rf "${work:?}/$ui_module_dir"
out="$(guard 2>&1)"; rc=$?
if [ "$rc" != 0 ] && grep -q "no view type found" <<< "$out"; then pass "a missing UI module fails"; else fail "missing UI module: rc=$rc out=$out"; fi
fresh; find "$work/Sources" -type f -name '*.swift' -delete
out="$(guard 2>&1)"; rc=$?
if [ "$rc" != 0 ] && grep -q "no .swift file in" <<< "$out"; then pass "a Sources/ with 0 Swift files fails"; else fail "empty Sources/: rc=$rc out=$out"; fi
fresh; find "$work/$ui_module_dir" -type f -name '*.swift' -delete
out="$(guard 2>&1)"; rc=$?
if [ "$rc" != 0 ] && grep -q "no .swift file in" <<< "$out"; then pass "a UI module with 0 Swift files fails"; else fail "empty UI module: rc=$rc out=$out"; fi
fresh; mkdir "$work/Sources/Locked" && chmod 000 "$work/Sources/Locked"
out="$(guard 2>&1)"; rc=$?
chmod 755 "$work/Sources/Locked"
if [ "$rc" != 0 ] && grep -q "find failed" <<< "$out"; then pass "an unreadable folder below Sources/ fails"; else fail "unreadable Sources/ subdir: rc=$rc out=$out"; fi
fresh; mkdir "$work/$ui_module_dir/Locked" && chmod 000 "$work/$ui_module_dir/Locked"
out="$(guard 2>&1)"; rc=$?
chmod 755 "$work/$ui_module_dir/Locked"
if [ "$rc" != 0 ] && grep -q "find failed" <<< "$out"; then pass "an unreadable folder below the UI module fails"; else fail "unreadable UI module subdir: rc=$rc out=$out"; fi
fresh; chmod 000 "$work/$app_file"
out="$(guard 2>&1)"; rc=$?
chmod 644 "$work/$app_file"
if [ "$rc" != 0 ] && grep -q "can't read" <<< "$out"; then pass "an unreadable Swift file in Sources/ fails"; else fail "unreadable Sources/ file: rc=$rc out=$out"; fi
fresh; printf 'import AppKit\nfinal class LinkedView: NSView {}\n' > "$work/LinkedTarget.swift"
ln -s "$work/LinkedTarget.swift" "$work/Sources/Linked.swift"
out="$(guard 2>&1)"; rc=$?
if [ "$rc" != 0 ] && grep -q "symlinks are not allowed" <<< "$out"; then pass "a symlinked Swift file in Sources/ fails"; else fail "symlink in Sources/: rc=$rc out=$out"; fi
fresh; printf 'import SwiftUI\nstruct LinkedModView: View { var body: some View { Text("x") } }\n' > "$work/LinkedModTarget.swift"
ln -s "$work/LinkedModTarget.swift" "$work/$ui_module_dir/Linked.swift"
out="$(guard 2>&1)"; rc=$?
if [ "$rc" != 0 ] && grep -q "symlinks are not allowed" <<< "$out"; then pass "a symlinked Swift file in the UI module fails"; else fail "symlink in UI module: rc=$rc out=$out"; fi
fresh; rm -rf "${work:?}/Agent"
out="$(guard 2>&1)"; rc=$?
if [ "$rc" != 0 ] && grep -q "no Agent/" <<< "$out"; then pass "a missing Agent/ fails"; else fail "missing Agent/: rc=$rc out=$out"; fi
fresh; find "$work/Agent" -type f -name '*.swift' -delete
out="$(guard 2>&1)"; rc=$?
if [ "$rc" != 0 ] && grep -q "no .swift file in .*/Agent$" <<< "$out"; then pass "an Agent/ with 0 Swift files fails"; else fail "empty Agent/: rc=$rc out=$out"; fi
fresh; printf 'import AppKit\nfinal class LinkedAgentView: NSView {}\n' > "$work/LinkedAgentTarget.swift"
ln -s "$work/LinkedAgentTarget.swift" "$work/Agent/Linked.swift"
out="$(guard 2>&1)"; rc=$?
if [ "$rc" != 0 ] && grep -q "symlinks are not allowed in .*/Agent:" <<< "$out"; then pass "a symlinked Swift file in Agent/ fails"; else fail "symlink in Agent/: rc=$rc out=$out"; fi
fresh; chmod 000 "$work/$agent_file"
out="$(guard 2>&1)"; rc=$?
chmod 644 "$work/$agent_file"
if [ "$rc" != 0 ] && grep -q "can't read .*/$agent_file" <<< "$out"; then pass "an unreadable Swift file in Agent/ fails"; else fail "unreadable Agent/ file: rc=$rc out=$out"; fi

# 2. SwiftUI views: in a new file, in an app file that imports no SwiftUI, in a folder below Sources/
fresh
cat > "$work/Sources/PlantedView.swift" <<'EOF'
import SwiftUI
struct PlantedBadge: View { var body: some View { Text("x") } }
EOF
planted "a planted SwiftUI view in a new file fails with the message" Sources/PlantedView.swift PlantedBadge
out="$(guard --list)"
if [ "$out" = $'Sources/PlantedView.swift\nSources/PlantedView.swift PlantedBadge' ]; then pass "--list names it and its file"; else fail "--list on a planted view: $out"; fi
fresh
cat >> "$work/$app_file" <<'EOF'

struct PlantedRow: View { var body: some View { Text("y") } }
public struct PlantedGeneric<Content: View>: View { let c: Content; public var body: some View { c } }
EOF
planted "planted SwiftUI views in an app file fail (plain, generic)" "$app_file" PlantedRow PlantedGeneric
fresh
mkdir -p "$work/Sources/Deeper"
printf 'import SwiftUI\nstruct PlantedDeep: View { var body: some View { Text("x") } }\n' > "$work/Sources/Deeper/Planted.swift"
planted "a view in a folder below Sources/ fails" Sources/Deeper/Planted.swift PlantedDeep
fresh
printf 'import SwiftUI\nstruct PlantedAgentBadge: View { var body: some View { Text("x") } }\n' > "$work/Agent/PlantedView.swift"
planted "a planted SwiftUI view in Agent/ fails with the message" Agent/PlantedView.swift PlantedAgentBadge
out="$(guard --list)"
if [ "$out" = $'Agent/PlantedView.swift\nAgent/PlantedView.swift PlantedAgentBadge' ]; then pass "--list names it and its file"; else fail "--list on a planted view in Agent/: $out"; fi
fresh
printf 'import SwiftUI\nlet plantedAgentValue = 1\n' > "$work/Agent/PlantedForm.swift"
out="$(guard 2>&1)"; rc=$?
if [ "$rc" != 0 ] && grep -qF "$message" <<< "$out" && grep -q "Agent/PlantedForm.swift imports SwiftUI" <<< "$out" && [ "$(guard --list)" = "Agent/PlantedForm.swift" ]; then
  pass "a planted \`import SwiftUI\` in Agent/ fails, and --list names the file"; else fail "SwiftUI import in Agent/: rc=$rc out=$out"; fi

# 3. AppKit: a subclass of a view, panel, window, menu, control or layer, and of one of the module's own classes or of an alias
fresh
cat >> "$work/$app_file" <<'EOF'

final class PlantedNSView: NSView {}
class PlantedPanel: NSPanel {}
final class PlantedMenu: NSMenu {}
final class PlantedWindow: NSWindow, NSWindowDelegate {}
final class PlantedController: NSViewController {}
final class PlantedHost: NSHostingController<PlantedRoot> {}
final class PlantedButton: AppKit.NSButton {}
final class PlantedText: NSTextView {}
final class PlantedSearch: NSSearchField {}
final class PlantedLayer: CAShapeLayer {}
typealias PlantedAlias = NSPanel
final class PlantedByAlias: PlantedAlias {}
EOF
planted "planted AppKit subclasses fail (a view, panel, menu, window, controller, hosting controller, button, text view, search field, layer, by an alias)" "$app_file" \
  PlantedNSView PlantedPanel PlantedMenu PlantedWindow PlantedController PlantedHost PlantedButton PlantedText PlantedSearch PlantedLayer PlantedByAlias
fresh
printf 'import AppKit\nopen class PlantedModuleBase: NSView {}\n' > "$work/$ui_module_dir/PlantedModuleBase.swift"
printf 'import %s\nfinal class PlantedOfModule: PlantedModuleBase {}\n' "$ui_module_name" > "$work/Sources/PlantedOfModule.swift"
planted "a subclass of one of the module's own AppKit classes fails" Sources/PlantedOfModule.swift PlantedOfModule

# 3b. framework view bases (WebKit, PDFKit, etc.)
fresh
cat > "$work/Sources/PlantedFrameworkViews.swift" <<'EOF'
import WebKit
import PDFKit
final class PlantedWeb: WKWebView {}
typealias PlantedWebAlias = WKWebView
final class PlantedWebByAlias: PlantedWebAlias {}
final class PlantedPDF: PDFView {}
final class PlantedPDFThumb: PDFThumbnailView {}
EOF
planted "planted framework view subclasses fail (WKWebView, alias of WKWebView, PDFView, PDFThumbnailView)" \
  Sources/PlantedFrameworkViews.swift PlantedWeb PlantedWebByAlias PlantedPDF PlantedPDFThumb

# 4. a conformance given in an extension
fresh
cat >> "$work/$app_file" <<'EOF'

extension Int: View { public var body: some View { Text("z") } }
extension PlantedElsewhere: @MainActor NSViewRepresentable {}
extension PlantedOther
    : Equatable, ViewModifier {}
struct PlantedBefore {} ; extension PlantedInline: ButtonStyle {}
EOF
planted "conformances given in extensions fail (View, NSViewRepresentable, over two lines, after a semicolon)" "$app_file" Int PlantedElsewhere PlantedOther PlantedInline

# 5. a file that imports SwiftUI but declares no view, in every form of the import
for form in 'import SwiftUI' 'import SwiftUI;' 'import struct SwiftUI.Text' '@_exported import SwiftUI' '@preconcurrency import SwiftUI' 'internal import SwiftUI' \
            'import AppKit; import SwiftUI' 'import SwiftUICore'; do
  fresh
  printf '%s\nlet plantedValue = 1\n' "$form" > "$work/Sources/PlantedForm.swift"
  out="$(guard 2>&1)"; rc=$?
  if [ "$rc" != 0 ] && grep -qF "$message" <<< "$out" && grep -q "Sources/PlantedForm.swift imports SwiftUI" <<< "$out"; then pass "a file with \`$form\` fails"; else fail "SwiftUI import form not seen: $form (rc=$rc)"; fi
done

# 6. what is no view: an app's own types, hosting a view of the module, an init or a constant added to one, words in comments and strings
fresh
cat >> "$work/$app_file" <<'EOF'

final class PlantedModel: ObservableObject {}
final class PlantedDelegate: NSObject, NSWindowDelegate, NSTextViewDelegate, NSMenuDelegate {}
enum PlantedEnum: String { case a }
extension SettingsPage { static let plantedWidth = 1 }
func plantedPanel() -> NSPanel { let p = NSPanel(); p.contentViewController = NSHostingController(rootView: SettingsPage.planted); return p }
typealias PlantedMenuType = NSMenu
EOF
quiet "a model, a delegate, an enum, an extension with no conformance, a hosted view and a type's other name are no view types"
fresh
printf 'import AppKit\n// import SwiftUI in a comment\nlet plantedText = "import SwiftUI"\nlet plantedOther = "struct PlantedInString: View {}"\n/* struct PlantedInBlock: View {} */\n' > "$work/Sources/PlantedQuiet.swift"
quiet "AppKit alone, and SwiftUI or a view named in a comment or a string, pass"
fresh
cat > "$work/Sources/PlantedFormat.swift" <<'EOF'
import Foundation
struct PlantedFormat: FormatStyle {
    func format(_ value: Int) -> String { "x" }
}
struct PlantedStyleNotView: ParseableFormatStyle, ShapeStyle {}
EOF
quiet "a Foundation FormatStyle (and a ShapeStyle) is no view type"

# 7. there is no way to list a view as allowed: the old list fails the guard by its presence, empty or naming the view, and so does
#    the old key that rewrote it
fresh
printf 'import SwiftUI\nstruct PlantedListed: View { var body: some View { Text("x") } }\n' > "$work/Sources/PlantedListed.swift"
printf 'file Sources/PlantedListed.swift\ntype Sources/PlantedListed.swift PlantedListed\n' > "$work/scripts/ui-legacy.txt"
planted "a view named in a scripts/ui-legacy.txt fails all the same" Sources/PlantedListed.swift PlantedListed
rm "$work/Sources/PlantedListed.swift"; : > "$work/scripts/ui-legacy.txt"
out="$(guard 2>&1)"; rc=$?
if [ "$rc" != 0 ] && grep -q "ui-legacy.txt is back" <<< "$out"; then pass "a scripts/ui-legacy.txt that comes back fails, empty too"; else fail "a list came back: rc=$rc out=$out"; fi
rm "$work/scripts/ui-legacy.txt"
guard --update-baseline > /dev/null 2>&1; rc=$?
if [ "$rc" = 64 ] && [ ! -e "$work/scripts/ui-legacy.txt" ]; then pass "--update-baseline is no option any more and writes nothing"; else fail "--update-baseline: rc=$rc"; fi

# 8. the answer is the branch's own: with a main that still has the list, with one that has none, with no main and with a ref that isn't
#    there (scratch git repositories: Sources/, Agent/, the module and the scripts of the real tree)
gr="$work.gitrepo"
git_() { git -C "$gr" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
for had in 1 0; do
  fresh; rm -rf "$gr"; mkdir -p "$gr"
  cp -R "$work/Sources" "$work/Agent" "$work/scripts" "$work/$(dirname "$ui_module_dir")" "$gr/"
  if [ "$had" = 1 ]; then
    printf 'file Sources/PlantedOld.swift\ntype Sources/PlantedOld.swift PlantedOld\n' > "$gr/scripts/ui-legacy.txt"
    printf 'import SwiftUI\nstruct PlantedOld: View { var body: some View { Text("x") } }\n' > "$gr/Sources/PlantedOld.swift"
    words="main still has the list"
  else words="main has no list"; fi
  git_ init -q -b main && git_ add -A && git_ commit -q -m main && git_ update-ref refs/remotes/origin/main main && git_ checkout -q -b feature
  if [ "$had" = 1 ]; then git_ rm -q scripts/ui-legacy.txt Sources/PlantedOld.swift && git_ commit -q -m drained; fi
  ok=1
  for ref in "" main origin/main no-such-ref; do
    out="$(UI_GUARD_MAIN="$ref" "$gr/scripts/ui-guard.sh" 2>&1)"; rc=$?
    [ "$rc" = 0 ] && grep -qF "0 view types, 0 SwiftUI files" <<< "$out" || { ok=0; echo "  UI_GUARD_MAIN='$ref': rc=$rc out=$out"; }
  done
  if [ "$ok" = 1 ]; then pass "$words: a branch with no UI in Sources/ passes, whatever UI_GUARD_MAIN names"; else fail "$words: a clean branch fails"; fi
  # the view main's list allowed comes back on the branch
  printf 'import SwiftUI\nstruct PlantedOld: View { var body: some View { Text("x") } }\n' > "$gr/Sources/PlantedOld.swift"
  ok=1
  for ref in "" origin/main; do
    out="$(UI_GUARD_MAIN="$ref" "$gr/scripts/ui-guard.sh" 2>&1)"; rc=$?
    [ "$rc" != 0 ] && grep -q "view type PlantedOld in Sources/PlantedOld.swift" <<< "$out" || { ok=0; echo "  UI_GUARD_MAIN='$ref': rc=$rc out=$out"; }
  done
  if [ "$ok" = 1 ]; then pass "$words: a view put back in Sources/ fails"; else fail "$words: a view put back passes"; fi
done
rm -rf "$gr"

# 9. the parents the scanner reads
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
planted "view-parent subclasses (to a fixed point), wrapped headers, *Style, Layout, a local view protocol and its conformers, NSSlider, CALayer, package/nonisolated and same-named nested types all fail" \
  Sources/PlantedMisses.swift PlantedSub PlantedSub2 PlantedWrapped PlantedStyle PlantedLayout PlantedProto PlantedConformer PlantedSlider PlantedLayer PlantedPackage \
  PlantedNonisolated PlantedAfterString Item 'Item#2'
out="$(guard 2>&1)"; ok=1
for t in PlantedInBlock PlantedInString PlantedNotAView; do grep -q "$t" <<< "$out" && { ok=0; echo "  wrongly flagged $t"; }; done
if [ "$ok" = 1 ]; then pass "beside them, a comment, a string and a ShapeStyle are not named"; else fail "the guard named what is no view: $out"; fi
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
struct PlantedToggle: ToggleStyle { func makeBody(configuration: Configuration) -> some View { Text("x") } }
struct PlantedQualified: SwiftUI.View { var body: some View { Text("x") } }
EOF
planted "an attribute before a parent (@MainActor View), a composition (View & Equatable), GeometryEffect, Transition, Scene, Commands, ToolbarContent, PreviewProvider, a SwiftUI style and SwiftUI.View all fail" \
  Sources/PlantedParents.swift PlantedActorView PlantedEquatableView PlantedSendable PlantedEffect PlantedTransition PlantedScene PlantedCommands PlantedToolbar PlantedPreview PlantedToggle PlantedQualified

# 9b. raw strings: #"..."# closes only on a quote and its hashes, and a backslash is an escape only with the hashes
fresh
cat > "$work/Sources/PlantedRawQuiet.swift" <<'EOF'
import Foundation
let rawOnly = #"struct PlantedRawOnly: View {}"#
let rawMulti = #"""
struct PlantedRawMultiOnly: WKWebView {}
"""#
EOF
quiet "a view or framework view named inside a raw string alone passes"
fresh
cat > "$work/Sources/PlantedRaw.swift" <<'EOF'
import SwiftUI
let rawOne = #"a \"# ; struct PlantedAfterRaw: View { var body: some View { Text("x") } }
let rawTwo = #"say "hi" struct PlantedInRaw: View"#
let rawThree = ##"a "# b \##(rawTwo) struct PlantedInRaw2: View"##
let rawFour = #"""
struct PlantedInRawMulti: View {}
"""#
let rawFive = #"a \#" struct PlantedInRawEscape: View"#
let rawSix = #"\#(rawOne) struct PlantedInRawInterp: View"#
struct PlantedAfterRawStrings: View { var body: some View { Text("y") } }
EOF
planted "raw strings: a view declared after a raw string ending in \\\" is seen" Sources/PlantedRaw.swift PlantedAfterRaw PlantedAfterRawStrings
out="$(guard 2>&1)"; ok=1
for t in PlantedInRaw PlantedInRaw2 PlantedInRawMulti PlantedInRawEscape PlantedInRawInterp; do grep -q "view type $t in" <<< "$out" && { ok=0; echo "  wrongly flagged $t"; }; done
if [ "$ok" = 1 ]; then pass "raw strings: view names inside raw strings are ignored"; else fail "raw strings: $out"; fi
for decl in 'let q = #"""#' 'let s = #"""a""#' 'let r = ##"""##'; do
  fresh
  printf 'import AppKit\n%s\nfinal class Hidden: NSView {}\n' "$decl" > "$work/Sources/PlantedRawTriple.swift"
  planted "raw strings: single-line \`$decl\` does not hide a following view" Sources/PlantedRawTriple.swift Hidden
done
fresh
cat > "$work/Sources/PlantedRawMultiValid.swift" <<'EOF'
import AppKit
let rawMultiValid = #"""
final class Fake: NSView {}
"""#
EOF
quiet "raw strings: valid multi-line #\"\"\"...\"\"\"# still ignores a view inside"

# 10. the module stamp (scripts/modules.sh, module_stamp): steady for the same inputs, different for another flag, another source,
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

# 10b. the widget's own copies (build_widget_modules, OUT/widget): a module below is the widget's copy where there is one, else the app's; and
#      what is left of a module whose folder is gone goes there too, the others and the libraries' stay
widget="$( repo="$repo"; . "$repo/scripts/modules.sh" >/dev/null 2>&1 || exit 1
  out="$work.stamps"; rm -rf "$out"; mkdir -p "$out/widget"
  printf 'let a = 1\n' > "$out/A.swift"
  st() { printf '%s\n' "$out/A.swift" | module_from="$out" module_stamp probe "$out/widget" -O dep; }
  printf 'app one\n' > "$out/dep.stamp"; a="$(st)"; printf 'app two\n' > "$out/dep.stamp"; b="$(st)"
  printf 'widget one\n' > "$out/widget/dep.stamp"; c="$(st)"; printf 'app three\n' > "$out/dep.stamp"; d="$(st)"; printf 'widget two\n' > "$out/widget/dep.stamp"; e="$(st)"
  [ "$a" != "$b" ] && [ "$b" != "$c" ] && [ "$c" = "$d" ] && [ "$d" != "$e" ] && echo stamps
  for n in audit_ui planted_gone kit; do touch "$out/widget/$n.stamp" "$out/widget/lib$n.a" "$out/widget/$n.swiftmodule"; done
  rm -f "$out/widget/dep.stamp"; said="$(drop_gone_modules "$out/widget" audit_ui)"
  [ "$said" = "  planted_gone: no longer in Modules/, removed" ] && [ "$(ls "$out/widget" | sort | tr '\n' ' ')" = "audit_ui.stamp audit_ui.swiftmodule kit.stamp kit.swiftmodule libaudit_ui.a libkit.a " ] && echo gone
  rm -rf "$out" )"
if [ "$widget" = $'stamps\ngone' ]; then pass "the widget's modules: stamped by the copy they import, and one whose folder is gone goes"; else fail "the widget's modules: only [$widget] holds"; fi

# 11. the module's import lint (module_lint in scripts/modules.sh): the real module passes; each planted rule fails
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

rm -rf "$work" "$work.stamps"
[ "$fails" = 0 ] && echo "uiguard: all passed" || echo "uiguard: $fails FAILED"
exit "$fails"
