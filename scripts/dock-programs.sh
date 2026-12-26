# Sourced by build.sh and Checks/run.sh after scripts/modules.sh (needs $repo and $kit_target): the two small programs that draw a
# profile's Dock icon, built the same way for the app and for the check that looks at what they hold (scripts/isolation.sh).
#
#   build_dock_tile OUT MODULES      OUT/DockTile: the Dock tile plug-in (DockTile/), which runs in the Dock's own shared process
#   build_icon_host OUT MODULES      OUT/AuditIconHost: the program of every profile's Dock icon app (IconHost/), with its symbols in it
#
# Both are compiled from the tile's own few sources (what it draws and its menu needs, each file saying so at its top), ProfileCore,
# CLUITokens and AppKit, never from the app's other code: no other view than the tile's own (DockTile/TileView.swift), no sign-in, Keychain,
# program or network code is even on the compile line, and a file here that reaches it fails the compile. The host also has the wait for the
# Trash (cl_kit's AppLifecycle, over SafeFS). For size (ship_flags, scripts/modules.sh), in the Swift 6 mode; the app compiles the same files in
# the Swift 5 mode with the rest of its own.
tile_sources=(DockTile/TileView.swift Sources/PluginProfile.swift Sources/DockTile.swift Sources/DockMenu.swift Sources/ClQuick.swift
  Sources/SafeRead.swift Sources/Painter.swift Sources/IconDesigns.swift Sources/StatusStyles.swift Sources/TileCountdown.swift
  Sources/StatusRecord.swift Sources/StatusFace.swift Sources/ClaudeStatus.swift Sources/AuditIPC.swift)
host_sources=(Sources/IconHostNotes.swift Sources/ManagerOpen.swift Sources/TrashWatch.swift)
dock_strip=(-Xlinker -dead_strip -Xlinker -dead_strip_dylibs)

build_dock_tile() {
  local out="$1" mods="$2" f link=()
  while IFS= read -r f; do link+=("$f"); done < <(ui_tokens_link "$mods")
  # (the load-time function, docktile_load.c, registers each copy's class)
  clang -O2 -arch arm64 -mmacosx-version-min=13.0 -c -o "$out/docktile_load.o" "$repo/DockTile/docktile_load.c" || return 1
  # (-disable-dynamic-actor-isolation: in the Swift 6 mode a call of the Dock's from another thread than the main one would end its shared
  # process, and every other app's tile with it; without the check it is as harmless as it was: DockTile/Plugin.swift)
  swiftc "${ship_flags[@]}" -swift-version 6 -Xfrontend -disable-dynamic-actor-isolation \
    -target arm64-apple-macos13.0 -application-extension -emit-library -module-name DockTile -o "$out/DockTile" \
    "$repo/DockTile/Plugin.swift" "${tile_sources[@]/#/$repo/}" "$out/docktile_load.o" "${link[@]}" -lProfileCore "${dock_strip[@]}"
}

build_icon_host() {
  local out="$1" mods="$2" f link=()
  while IFS= read -r f; do link+=("$f"); done < <(ui_tokens_link "$mods")
  swiftc "${ship_flags[@]}" -gline-tables-only -swift-version 6 -target arm64-apple-macos13.0 -module-name AuditIconHost -o "$out/AuditIconHost" \
    "$repo"/IconHost/*.swift "${tile_sources[@]/#/$repo/}" "${host_sources[@]/#/$repo/}" "${link[@]}" -lAppLifecycle -lSafeFS -lProfileCore \
    -framework ServiceManagement "${dock_strip[@]}"
}
