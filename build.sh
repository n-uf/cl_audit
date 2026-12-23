#!/bin/bash
# Build "cl_audit" (the settings app) and install it into /Applications, then bring the
# per-account Dock icon apps up to date from the local account list.
#   ./build.sh               build, install, update the icons
#   ./build.sh --no-install  build into ./build only
#   ./build.sh --clean       (with either) remove the built modules first (build/modules), so every module is compiled again
# Every build first checks that the vendored cl_kit and cl_ui are exactly their tags (scripts/vendor.sh --check: a hash compare,
# no network). CL_UI_LOCAL=<a cl_ui worktree> builds against that checkout instead of the tag (for a try: scripts/modules.sh);
# such a build is never installed: ./build.sh refuses, only --no-install builds. AGENT_USAGE_LOCAL=<a folder with a built
# agent-usage> is the same for that library (scripts/agent-usage.sh), and refused the same way.
# Signed ad hoc, unless CL_SIGN_ID names a Developer ID identity (scripts/signing.sh, docs/signing.md).
# Accounts are set up in the app's window and saved on this Mac in
# ~/Library/Application Support/usage-n-uf/accounts.json (see accounts.example.json).
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
out="$here/build"
dest="/Applications"   # Spotlight finds apps here; earlier versions used ~/Applications
name="cl_audit"
install=1
clean=0
for a in "$@"; do
  case "$a" in
    --no-install) install=0 ;;
    --clean) clean=1 ;;
    # --check-signing: the signing plan (identity, notary profile, what it would sign in order), building and signing nothing
    --check-signing) . "$here/scripts/signing.sh"; check_signing; exit 0 ;;
    *) echo "unknown argument: $a (--no-install, --clean, --check-signing)" >&2; exit 64 ;;
  esac
done
# YY.M.R from VERSION (set by scripts/release.sh); the build number counts commits, so it only grows.
version="$(tr -d '[:space:]' < "$here/VERSION")"
build="$(git -C "$here" rev-list --count HEAD 2>/dev/null || echo 1)"

# An install carries what a tag has, never a try: with CL_UI_LOCAL set the build would hold a cl_ui no tag names. Found out now,
# not after the build.
if [ $install = 1 ] && [ -n "${CL_UI_LOCAL:-}" ]; then
  echo "refusing to install: CL_UI_LOCAL is set ($CL_UI_LOCAL), so this build would carry a cl_ui that no tag has. Unset it, or build with --no-install." >&2
  exit 1
fi
if [ $install = 1 ] && [ -n "${AGENT_USAGE_LOCAL:-}" ]; then
  echo "refusing to install: AGENT_USAGE_LOCAL is set ($AGENT_USAGE_LOCAL), so this build would carry an agent-usage that no tag has. Unset it, or build with --no-install." >&2
  exit 1
fi
# The vendored copies are exactly their tags (cl_ui's and agent-usage's left out while LOCAL), so code that needs an unreleased
# cl_kit, cl_ui or agent-usage fails here, in any normal build, and never ships.
"$here/scripts/vendor.sh" --check

# (everything but the built modules, which their content stamps keep or rebuild: scripts/modules.sh)
mkdir -p "$out"; find "$out" -mindepth 1 -maxdepth 1 ! -name modules -exec rm -rf {} +
mods="$out/modules"
if [ "$clean" = 1 ]; then echo "removing the built modules ($mods)…"; rm -rf "$mods"; fi
# The shared modules, from the vendored cl_kit tag (Vendor/CL_KIT; scripts/vendor.sh copies a tag), built first as static
# libraries in their layers by cl_kit's own recipe (scripts/modules.sh): ProfileCore (Core/: the rules, Foundation only,
# built as an app extension may use it, so the widget and the Dock tile plug-in link it too), Runs (Run/: the one runner and
# the cleaned environment of a `claude` run; the app only) and ClaudeAuth (Auth/: a profile's one folder's Claude Code
# sign-in; the app only: never the widget or the plug-in). The read-only Keychain read is cl_audit's own (Sources/Keychain.swift).
repo="$here"
# New UI goes in Modules/audit_ui/, not Sources/ (scripts/ui-guard.sh; the baseline is scripts/ui-legacy.txt): fails the build here
"$here/scripts/ui-guard.sh"
. "$here/scripts/modules.sh"
# the agent-usage library (the usage logic: Vendor/AGENT_USAGE; vendor.sh --check above has it in place): linked into the app, never the widget or the plug-in
. "$here/scripts/agent-usage.sh"
# sign(): ad hoc, or the Developer ID with the hardened runtime when CL_SIGN_ID is set; inside out, in sign_plan's order
. "$here/scripts/signing.sh"
ent=(); while IFS= read -r f; do ent+=("$f"); done < <(dev_entitlements "$here")   # (none for an ad hoc build)
modules_t0="$(date +%s)"
echo "compiling the shared modules (cl_kit $modules_tag)…"
build_modules "$mods" -O
# and AddressPrivacy (cl_kit's Privacy/: how an account address is hidden on screen), a fourth, standalone one: the app
# links it, and so does the widget (its Capacity widget draws with audit_ui, which imports it; the file it reads holds no address
# the setting hides); the Dock tile plug-in (which draws no address) doesn't
echo "compiling AddressPrivacy…"
build_privacy "$mods" -O
# and MenuRows (cl_kit's MenuRows/: the menu bar menu's account rows, over AddressPrivacy only). Its flags go before
# AddressPrivacy's, as cl_kit says
echo "compiling MenuRows…"
build_menurows "$mods" -O
# and cl_ui (the look: the vendored tag Vendor/CL_UI names, or CL_UI_LOCAL's worktree), over nothing of ours: it imports
# SwiftUI and AppKit only; the app and cl_audit's own modules link it
echo "compiling cl_ui…"
build_ui "$mods" -O
# and cl_audit's own modules (Modules/<name>/, in module_order; today audit_ui), over the kit's and cl_ui
build_local_modules "$mods" -O
echo "modules ready in $(( $(date +%s) - modules_t0 )) s"
local_link=(); while IFS= read -r f; do local_link+=("$f"); done < <(local_modules_link "$mods")
privacy=(); while IFS= read -r f; do privacy+=("$f"); done < <(menurows_link "$mods"; privacy_link "$mods")
echo "compiling…"
# One compile for the app (its Dock tile plug-in's sources included, so the app and the checks have its code too); the plug-in
# itself is compiled on its own below, from its few sources and ProfileCore.
mkdir -p "$out/obj"
# (the whole module at once, -wmo, so what nothing uses is found; the line tables are for the symbol file below, not for the app)
(cd "$out/obj" && swiftc -O -wmo -gline-tables-only -swift-version 5 -target arm64-apple-macos13.0 -module-name UsageDock -c \
  "$here"/Sources/*.swift "$here/Widget/WidgetViews.swift" "$here/DockTile/Plugin.swift" -I "$mods" "${usage_import[@]}")
frameworks=(-framework AppKit -framework SwiftUI -framework Charts -framework Security -framework ServiceManagement
  -framework UserNotifications -framework WidgetKit)
swiftc -target arm64-apple-macos13.0 -o "$out/UsageDock" "$out"/obj/*.o \
  ${local_link[@]+"${local_link[@]}"} -L "$mods" -lProfileCore -lClaudeAuth -lRuns "${privacy[@]}" "${usage_link[@]}" "${frameworks[@]}" \
  -Xlinker -dead_strip -Xlinker -dead_strip_dylibs
# Every Dock icon app is a copy of this program, so it carries no more than it runs: code nothing reaches is left out (above), and
# the symbols go into build/UsageDock.dSYM, which stays here (it names this build's by its UUID, for reading a crash report:
# atos -o build/UsageDock.dSYM/Contents/Resources/DWARF/UsageDock -l <load address> <address>), then out of the program.
# Changing a program undoes its signature, and Apple silicon starts none without one: signed again here, as the linker had (each
# copy in the bundles is signed with its own identifier below).
linked="$(stat -f %z "$out/UsageDock")"
dsymutil -o "$out/UsageDock.dSYM" "$out/UsageDock"
strip -S -x "$out/UsageDock" 2>/dev/null
codesign --force --sign - "$out/UsageDock" 2>/dev/null
[ -n "$(dwarfdump --uuid "$out/UsageDock" | awk '{ print $2 }')" ] \
  && [ "$(dwarfdump --uuid "$out/UsageDock" | awk '{ print $2 }')" = "$(dwarfdump --uuid "$out/UsageDock.dSYM" | awk '{ print $2 }')" ] \
  || { echo "build/UsageDock.dSYM isn't this build's: its UUID differs" >&2; exit 1; }
echo "UsageDock: $linked bytes linked, $(stat -f %z "$out/UsageDock") without its symbols"
# The Dock tile plug-in runs inside the Dock's shared process: it is built from its own few sources (what the tile draws
# and its menu needs, each file saying so at its top) with ProfileCore and AppKit only, never the app's other code (no
# sign-in, Keychain, process or network code is even linked in). A file here that reaches the app's other code fails this
# compile. The load-time function (docktile_load.c) registers each copy's class.
echo "compiling the Dock tile plug-in…"
clang -O2 -arch arm64 -mmacosx-version-min=13.0 -c -o "$out/docktile_load.o" "$here/DockTile/docktile_load.c"
# (the status record, its codec and the face are cl_audit's own now: Sources/StatusRecord.swift, Sources/StatusFace.swift)
plugin_sources=(DockTile/Plugin.swift Sources/PluginProfile.swift Sources/DockTile.swift Sources/DockMenu.swift Sources/ClQuick.swift
  Sources/SafeRead.swift Sources/Painter.swift Sources/IconDesigns.swift Sources/StatusStyles.swift Sources/TileCountdown.swift
  Sources/StatusRecord.swift Sources/StatusFace.swift Sources/ClaudeStatus.swift)
swiftc -O -swift-version 5 -target arm64-apple-macos13.0 -emit-library -module-name DockTile -o "$out/DockTile" \
  "${plugin_sources[@]/#/$here/}" "$out/docktile_load.o" -I "$mods" -L "$mods" -lProfileCore -framework AppKit \
  -Xlinker -dead_strip -Xlinker -dead_strip_dylibs
# and it stays that way: the built plug-in links nothing but the system's own libraries, and carries no Keychain, process,
# network, sign-in (ClaudeAuth), runner (Runs) or Keychain-read (cl_audit's KeychainSignIn) code. Anything else fails the build.
plugin_id="$(otool -D "$out/DockTile" | tail -n 1)"
plugin_libs="$(otool -L "$out/DockTile" | tail -n +2 | awk '{print $1}' | grep -vxF "$plugin_id" \
  | grep -vE '^(/System/Library/|/usr/lib/)' || true)"
plugin_syms="$(nm "$out/DockTile" | grep -E '_SecItem|_SecKeychain|_OBJC_CLASS_\$_NSTask|_posix_spawn|_fork$|_execv|_nw_|_CFNetwork|_CFHTTP|_CFSocket|_OBJC_CLASS_\$_NSURLSession|\$s10ClaudeAuth|\$s4Runs|KeychainSignIn|_au_eval|_au_reader_|_au_v2_|_au_providers|_au_discover|_au_claude_folder_identity' || true)"
if [ -n "$plugin_libs" ] || [ -n "$plugin_syms" ]; then
  echo "the Dock tile plug-in reaches more than it may:" >&2
  [ -n "$plugin_libs" ] && echo "  links: $plugin_libs" >&2
  [ -n "$plugin_syms" ] && echo "  symbols: $(echo "$plugin_syms" | awk '{print $NF}' | sort -u | head -20 | tr '\n' ' ')" >&2
  exit 1
fi

app="$out/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$out/UsageDock" "$app/Contents/MacOS/UsageDock"
"$out/UsageDock" --render-app-iconset "$out/AppIcon.iconset" panel   # the default app icon (Settings ▸ General ▸ App icon)
iconutil -c icns -o "$app/Contents/Resources/AppIcon.icns" "$out/AppIcon.iconset"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.usage-n-uf</string>
  <key>CFBundleName</key><string>$name</string>
  <key>CFBundleDisplayName</key><string>$name</string>
  <key>CFBundleExecutable</key><string>UsageDock</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$build</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>After a switch, cl_audit sends the profile's own Claude window one link: a new session there that arranges its sidebar as before.</string>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>cl_audit</string>
    <key>CFBundleURLSchemes</key><array><string>cl-audit</string></array>
  </dict></array>
</dict>
</plist>
PLIST

# The cl_audit agent: the same program in a helper app inside cl_audit.app, registered as its one login item
# (Sources/Agent.swift). Signed first, then sealed into cl_audit.app's own signature.
helper="$app/Contents/Library/LoginItems/$name Agent.app"
mkdir -p "$helper/Contents/MacOS" "$helper/Contents/Resources"
cp "$out/UsageDock" "$helper/Contents/MacOS/UsageDock"
cp "$app/Contents/Resources/AppIcon.icns" "$helper/Contents/Resources/AppIcon.icns"
cat > "$helper/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.usage-n-uf-agent</string>
  <key>CFBundleName</key><string>$name Agent</string>
  <key>CFBundleDisplayName</key><string>$name Agent</string>
  <key>CFBundleExecutable</key><string>UsageDock</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$build</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
# launchd runs the helper from this plist (SMAppService.agent): at login, and again if it crashes.
mkdir -p "$app/Contents/Library/LaunchAgents"
cat > "$app/Contents/Library/LaunchAgents/local.usage-n-uf-agent.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>local.usage-n-uf-agent</string>
  <key>BundleProgram</key><string>Contents/Helpers/cl_audit-agent</string>
  <key>AssociatedBundleIdentifiers</key><array><string>local.usage-n-uf</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
  <key>ProcessType</key><string>Interactive</string>
</dict>
</plist>
PLIST
# What launchd starts: a tiny launcher (Launcher/main.c) that hands over to the agent. Built the same way it comes
# out byte for byte the same, so an update doesn't change it and macOS goes on accepting it without a new notice
# (Launcher/PIN holds its hash; scripts/launcher-pin.sh compares it, and Checks/run.sh launcher tries it).
# (Under a Developer ID macOS knows it by its team instead, so that holds across updates too.)
# The signing below goes inside out, in scripts/signing.sh's sign_plan order (the order --check-signing prints): the
# launcher, the agent, the widget, the Dock tile plug-in, then the app. A new nested piece goes into both.
mkdir -p "$app/Contents/Helpers"
clang -O2 -arch arm64 -mmacosx-version-min=13.0 -o "$app/Contents/Helpers/cl_audit-agent" "$here/Launcher/main.c"
sign "$app/Contents/Helpers/cl_audit-agent" --identifier local.usage-n-uf-agent-launcher
sign "$helper" ${ent[@]+"${ent[@]}"}

# The widget (Widget/Widget.swift): every profile's limits on the desktop or in Notification Center. A sandboxed
# extension that may only read the agent's folder (one read-only exception, Widget/widget.entitlements). macOS 14
# and later; signed before cl_audit.app, which seals it. The Dock icon copies leave it out. Its second widget, Capacity,
# draws with the UI module (audit_ui, with cl_ui and AddressPrivacy under it) linked in, over the one file it reads.
wx="$app/Contents/PlugIns/$name Widget.appex"
mkdir -p "$wx/Contents/MacOS"
echo "compiling the widget…"
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 -application-extension -parse-as-library \
  -o "$wx/Contents/MacOS/cl_audit-widget" "$here/Widget/Widget.swift" "$here/Widget/WidgetViews.swift" "$here/Widget/CapacityWidgetFeed.swift" \
  "$here/Sources/TileCountdown.swift" "$here/Sources/StatusRecord.swift" "$here/Sources/ClaudeStatus.swift" \
  ${local_link[@]+"${local_link[@]}"} -L "$mods" -lProfileCore "${privacy[@]}" \
  -framework WidgetKit -framework SwiftUI -framework AppKit -framework Charts -Xlinker -dead_strip -Xlinker -dead_strip_dylibs \
  -Xlinker -e -Xlinker _NSExtensionMain
# (the widget reads the agent's status file and nothing else: the agent-usage library is not in it)
if nm "$wx/Contents/MacOS/cl_audit-widget" | grep -qE '_au_eval|_au_reader_|_au_v2_|_au_providers|_au_discover|_au_claude_folder_identity'; then echo "the widget links the agent-usage library" >&2; exit 1; fi
cat > "$wx/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.usage-n-uf.widget</string>
  <key>CFBundleName</key><string>$name Widget</string>
  <key>CFBundleDisplayName</key><string>$name</string>
  <key>CFBundleExecutable</key><string>cl_audit-widget</string>
  <key>CFBundlePackageType</key><string>XPC!</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$build</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSExtension</key><dict><key>NSExtensionPointIdentifier</key><string>com.apple.widgetkit-extension</string></dict>
</dict>
</plist>
PLIST
sign "$wx" --entitlements "$here/Widget/widget.entitlements"

# The Dock tile plug-in (DockTile/Plugin.swift): the Dock draws a profile's tile with it while its Dock icon app isn't
# running. Unused in cl_audit.app (which names no Dock tile plug-in); each Dock icon app gets its own copy, named for
# its profile (Installer.installTile). Signed before cl_audit.app, which seals it.
tile="$app/Contents/PlugIns/Dock Tile.docktileplugin"
mkdir -p "$tile/Contents/MacOS"
cp "$out/DockTile" "$tile/Contents/MacOS/DockTile"
cat > "$tile/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.usage-n-uf.docktile</string>
  <key>CFBundleName</key><string>Dock Tile</string>
  <key>CFBundleExecutable</key><string>DockTile</string>
  <key>CFBundlePackageType</key><string>BNDL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$build</string>
  <key>NSPrincipalClass</key><string>ClAuditDockTileBase</string>
</dict>
</plist>
PLIST
sign "$tile"
sign "$app" ${ent[@]+"${ent[@]}"}
# what came out: the plug-in and the widget without the agent-usage library, the macOS each starts on, the signature, the launcher
# byte for byte the pinned one (Launcher/PIN), each program's size
"$here/scripts/app-report.sh" "$app"
echo "built $name $version ($build)"
[ -z "${CL_UI_LOCAL:-}" ] || echo "cl_ui: LOCAL $ui_root $ui_describe: this build is a try, not installable"
[ -z "${AGENT_USAGE_LOCAL:-}" ] || echo "agent-usage: LOCAL ${usage_ident#local }: this build is a try, not installable"

if [ $install = 1 ]; then
  pkill -f "$dest/$name.app/Contents/MacOS/UsageDock" 2>/dev/null || true
  # the widget: macOS keeps running the copy it started until that process ends, so the new one is used only after
  pkill -f "$dest/$name.app/Contents/PlugIns/$name Widget.appex/Contents/MacOS/cl_audit-widget" 2>/dev/null || true
  mkdir -p "$dest"
  rm -rf "$dest/$name.app"
  cp -R "$app" "$dest/"
  echo "installed $dest/$name.app"
  # Replacing the app drops its widget from macOS ("unknown extension") until something registers it again: register
  # the app and the widget now, so placed widgets keep working and the redraw asked for by --sync reaches them.
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$dest/$name.app"
  pluginkit -a "$dest/$name.app/Contents/PlugIns/$name Widget.appex" 2>/dev/null || true
  # Earlier versions were called "Claude Usage" and "cl-audit"; the icon apps are renamed by --sync.
  for old in "Claude Usage" "cl-audit"; do
    if [ "$old" != "$name" ] && [ -d "$dest/$old.app" ]; then
      pkill -f "$dest/$old.app/Contents/MacOS/UsageDock" 2>/dev/null || true
      rm -rf "$dest/$old.app"; echo "removed the old $dest/$old.app"
    fi
  done
  # Earlier versions installed the settings app in ~/Applications; the icon apps move with --sync.
  if [ -d "$HOME/Applications/$name.app" ]; then rm -rf "$HOME/Applications/$name.app"; echo "removed the old ~/Applications/$name.app"; fi
  # Update the per-account icon apps from the account list (does nothing before the first setup).
  "$dest/$name.app/Contents/MacOS/UsageDock" --sync
fi
