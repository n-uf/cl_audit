#!/bin/bash
# Build "cl_audit" (the settings app) and install it into /Applications, then bring the
# per-account Dock icon apps up to date from the local account list.
#   ./build.sh               build, install, update the icons
#   ./build.sh --no-install  build into ./build only
#   ./build.sh --clean       (with either) remove the built modules first (build/modules), so every module is compiled again
# Every build first checks that the vendored cl_kit and cl_ui are exactly their tags (scripts/vendor.sh --check: a hash compare,
# no network). CL_KIT_LOCAL=<a cl_kit checkout> and CL_UI_LOCAL=<a cl_ui checkout> build against those instead of the tags (for a try:
# scripts/modules.sh), AGENT_USAGE_LOCAL=<a folder with a built agent-usage> against that library (scripts/agent-usage.sh). A build with
# any of them is never installed: ./build.sh refuses, only --no-install builds.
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

# An install carries what a tag has, never a try: with one of these set the build would hold a library no tag names. Found out now,
# not after the build.
for v in CL_KIT_LOCAL CL_UI_LOCAL AGENT_USAGE_LOCAL; do
  if [ $install = 1 ] && [ -n "${!v:-}" ]; then
    echo "refusing to install: $v is set (${!v}), so this build would carry a library that no tag has. Unset it, or build with --no-install." >&2
    exit 1
  fi
done
# The vendored copies are exactly their tags (those left out while LOCAL), so code that needs an unreleased cl_kit, cl_ui or
# agent-usage fails here, in any normal build, and never ships.
"$here/scripts/vendor.sh" --check

# (everything but the built modules, which their content stamps keep or rebuild: scripts/modules.sh)
mkdir -p "$out"; find "$out" -mindepth 1 -maxdepth 1 ! -name modules -exec rm -rf {} +
mods="$out/modules"
if [ "$clean" = 1 ]; then echo "removing the built modules ($mods)…"; rm -rf "$mods"; fi
# The shared modules, built first as static libraries in their layers by cl_kit's and cl_ui's own recipes (scripts/modules.sh). Who
# links what: the app and its agent all of them (the agent audit_ui's file by file build, as the widget); the widget ProfileCore,
# AddressPrivacy and the views (CLUI, audit_ui); the Dock tile plug-in and the Dock icon host ProfileCore and CLUITokens alone. The
# read-only Keychain read is cl_audit's own (Sources/Keychain.swift).
repo="$here"
# All UI is in Modules/audit_ui/, none in Sources/ or Agent/ (scripts/ui-guard.sh): a view or a SwiftUI import there fails the build here
"$here/scripts/ui-guard.sh"
. "$here/scripts/modules.sh"
# agent-usage's consumer library (the usage logic: Vendor/AGENT_USAGE; vendor.sh --check above has it in place): linked into the app and
# its agent alone
. "$here/scripts/agent-usage.sh"
. "$here/scripts/agent-program.sh"
. "$here/scripts/dock-programs.sh"
# sign(): ad hoc, or the Developer ID with the hardened runtime when CL_SIGN_ID is set; inside out, in sign_plan's order
. "$here/scripts/signing.sh"
ent=(); while IFS= read -r f; do ent+=("$f"); done < <(dev_entitlements "$here")   # (none for an ad hoc build)
modules_t0="$(date +%s)"
echo "compiling the shared modules (cl_kit $modules_tag)…"
build_modules "$mods" -O
echo "compiling AgentUsageExchange, AgentUsageDirect…"
build_direct "$mods" -O
echo "compiling AddressPrivacy…"
build_privacy "$mods" -O
echo "compiling MenuRows…"
build_menurows "$mods" -O
echo "compiling cl_ui…"
build_ui "$mods" -O
# and cl_audit's own modules (Modules/<name>/, in module_order; today audit_ui), over the kit's and cl_ui: for size, each as a whole
# (ship_flags), and once more file by file for the widget and the agent, which take little of them
build_local_modules "$mods" -O
build_widget_modules "$mods" -O
echo "modules ready in $(( $(date +%s) - modules_t0 )) s"
local_link=(); while IFS= read -r f; do local_link+=("$f"); done < <(local_modules_link "$mods")
widget_link=(); while IFS= read -r f; do widget_link+=("$f"); done < <(widget_modules_link "$mods")
kit_flags=(); while IFS= read -r f; do kit_flags+=("$f"); done < <(app_link "$mods" "$usage_lib")
privacy=(); while IFS= read -r f; do privacy+=("$f"); done < <(menurows_link "$mods"; privacy_link "$mods")
strip_link=(-Xlinker -dead_strip -Xlinker -dead_strip_dylibs)

# finish_program NAME: build/NAME carries no more than it runs (code nothing reaches was left out by the linker): its symbols go into
# build/NAME.dSYM, which stays here (it names this build's by its UUID, for reading a crash report: atos -o
# build/NAME.dSYM/Contents/Resources/DWARF/NAME -l <load address> <address>), then out of the program. Changing a program undoes its
# signature, and Apple silicon starts none without one: signed again here, as the linker had (each copy in the bundles is signed with its
# own identifier below).
finish_program() {
  local p="$out/$1" linked
  linked="$(stat -f %z "$p")"
  dsymutil -o "$p.dSYM" "$p"
  strip -S -x "$p" 2>/dev/null
  codesign --force --sign - "$p" 2>/dev/null
  [ -n "$(dwarfdump --uuid "$p" | awk '{ print $2 }')" ] \
    && [ "$(dwarfdump --uuid "$p" | awk '{ print $2 }')" = "$(dwarfdump --uuid "$p.dSYM" | awk '{ print $2 }')" ] \
    || { echo "build/$1.dSYM isn't this build's: its UUID differs" >&2; return 1; }
  echo "$1: $linked bytes linked, $(stat -f %z "$p") without its symbols"
}

echo "compiling…"
# One compile for the app (its Dock tile plug-in's sources included, so the app and the checks have its code too); the plug-in
# itself is compiled on its own below, from its few sources, ProfileCore and CLUITokens.
mkdir -p "$out/obj"
# (ship_flags: for size, and the whole module at once, so what nothing uses is found; the line tables are for the symbol file, not for the
# app. In the Swift 6 mode, with no warning of it, as the agent, the modules, the widget and the two Dock programs are)
(cd "$out/obj" && swiftc "${ship_flags[@]}" -gline-tables-only -swift-version 6 -target arm64-apple-macos13.0 -module-name UsageDock -c \
  "$here"/Sources/*.swift "$here/Widget/WidgetViews.swift" "$here"/DockTile/*.swift -I "$mods")
frameworks=(-framework AppKit -framework SwiftUI -framework Charts -framework Security -framework ServiceManagement
  -framework UserNotifications -framework WidgetKit)
swiftc -target arm64-apple-macos13.0 -o "$out/UsageDock" "$out"/obj/*.o \
  ${local_link[@]+"${local_link[@]}"} "${kit_flags[@]}" "${usage_link[@]}" "${frameworks[@]}" "${strip_link[@]}"
finish_program UsageDock
# The agent runs all day with no window: a program of its own, from the sources it needs (scripts/agent-program.sh)
echo "compiling the agent…"
build_agent_program "$out" "$mods"
finish_program UsageDock-agent
# The Dock tile plug-in runs inside the Dock's shared process, and the Dock icon host (IconHost/) in each profile's Dock icon app: both
# from the tile's own few sources, never the app's other code (scripts/dock-programs.sh; what they hold in the end: scripts/app-report.sh)
echo "compiling the Dock tile plug-in…"
build_dock_tile "$out" "$mods"
echo "compiling the Dock icon host…"
build_icon_host "$out" "$mods"
finish_program AuditIconHost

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

# The cl_audit agent: its own small program in a helper app inside cl_audit.app, registered as its one login item
# (Sources/Agent.swift). Signed first, then sealed into cl_audit.app's own signature. (Its program keeps the name UsageDock: the pinned
# launcher starts it by that path, and Installer.buildStamp reads it there.)
helper="$app/Contents/Library/LoginItems/$name Agent.app"
mkdir -p "$helper/Contents/MacOS" "$helper/Contents/Resources"
cp "$out/UsageDock-agent" "$helper/Contents/MacOS/UsageDock"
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
# launcher, the Dock icon host, the agent, the widget, the Dock tile plug-in, then the app. A new nested piece goes into both.
mkdir -p "$app/Contents/Helpers"
clang -O2 -arch arm64 -mmacosx-version-min=13.0 -o "$app/Contents/Helpers/cl_audit-agent" "$here/Launcher/main.c"
sign "$app/Contents/Helpers/cl_audit-agent" --identifier local.usage-n-uf-agent-launcher
# The program of every Dock icon app (IconHost/): cl_audit makes each profile's app around a copy of it (Installer.install). No
# entitlement under any identity: it reads the agent's files, draws, and asks the agent for everything else.
cp "$out/AuditIconHost" "$app/Contents/Helpers/AuditIconHost"
sign "$app/Contents/Helpers/AuditIconHost" --identifier local.usage-n-uf.icon-host
sign "$helper" ${ent[@]+"${ent[@]}"}

# The widget (Widget/Widget.swift): every profile's limits on the desktop or in Notification Center. A sandboxed
# extension that may only read public-summaries in the agent's folder (one read-only exception, Widget/widget.entitlements). macOS 14
# and later; signed before cl_audit.app, which seals it. The Dock icon copies leave it out. Its second widget, Capacity,
# draws with the UI module (audit_ui, with CLUI and AddressPrivacy under it) linked in, over the one file it reads. It never holds the
# agent-usage library (scripts/app-report.sh).
wx="$app/Contents/PlugIns/$name Widget.appex"
mkdir -p "$wx/Contents/MacOS"
echo "compiling the widget…"
swiftc -O -wmo -swift-version 6 -target arm64-apple-macos14.0 -application-extension -parse-as-library \
  -o "$wx/Contents/MacOS/cl_audit-widget" "$here/Widget/Widget.swift" "$here/Widget/WidgetViews.swift" "$here/Widget/CapacityWidgetFeed.swift" \
  "$here/Sources/TileCountdown.swift" "$here/Sources/StatusRecord.swift" "$here/Sources/ClaudeStatus.swift" "$here/Sources/PublicSummaries.swift" \
  "${widget_link[@]}" -L "$mods" -lProfileCore "${privacy[@]}" \
  -framework WidgetKit -framework SwiftUI -framework AppKit -framework Charts "${strip_link[@]}" \
  -Xlinker -e -Xlinker _NSExtensionMain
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
# what came out: what the plug-in, the Dock icon host and the widget must not hold, the macOS each starts on, the signature, the launcher
# byte for byte the pinned one (Launcher/PIN), each program's size. Anything wrong fails the build
"$here/scripts/app-report.sh" "$app"
echo "built $name $version ($build)"
[ -z "${CL_KIT_LOCAL:-}" ] || echo "cl_kit: LOCAL $modules_kit $modules_describe: this build is a try, not installable"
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
