# Sourced by build.sh after scripts/modules.sh and scripts/agent-usage.sh (needs $repo, $usage_lib and $usage_link): the program of the
# cl_audit agent, which runs all day, with what it needs and nothing else.
#
#   build_agent_program OUT MODULES      OUT/UsageDock-agent, with its symbols in it (build.sh's finish_program takes them out). In the app
#                                        it is cl_audit Agent.app/Contents/MacOS/UsageDock: the pinned launcher starts it by that name
#
# Compiled from Agent/AgentMain.swift and the sources below: what Sources/AgentDelegate.swift reaches, file by file. None of what moves, backs up,
# exports, imports or restores sessions, of Uninstall, of the settings, the dashboard, the first run or the widget's views is on the compile
# line, and a file here that comes to reach one fails the compile: then take the reach out, or put what both need in a file of its own.
# (What only cl_audit's own program can do, the agent runs that program for: the modes in Sources/main.swift.)
#
# It draws the menu bar's and the Dock icons' panels, so it links the screens module and cl_ui, the copy of audit_ui built file by file
# (build_widget_modules): the linker takes the few files these panels need, and leaves the pages and the charts out. What it holds in the
# end is read from the built file (scripts/app-report.sh). For size (ship_flags), in the Swift 6 mode, with no warning of it, as the
# app is, which compiles the same files. (A few check suites compile a source or two in the Swift 5 mode: such a source keeps to what
# both take.)
agent_sources=(
  Sources/AccountBook.swift Sources/AccountList.swift Sources/AccountNames.swift Sources/AccountResolver.swift Sources/Accounts.swift
  Sources/AccountSupport.swift Sources/AccountTypes.swift Sources/AccountView.swift Sources/ActiveProfiles.swift
  Sources/AddressSetting.swift Sources/AddressSettings.swift Sources/Agent.swift Sources/AgentDelegate.swift Sources/AgentTrash.swift
  Sources/AppSignIn.swift Sources/AppSignInWindow.swift Sources/AppTrash.swift Sources/AuditIPC.swift Sources/AuthReturn.swift
  Sources/Capacity.swift Sources/CapacityBar.swift Sources/CapacityBarItem.swift Sources/CapacityBillingRows.swift
  Sources/CapacityCard.swift Sources/CapacityGathering.swift Sources/CapacityModel.swift Sources/CapacityMoney.swift
  Sources/CapacityOptions.swift Sources/CapacityPace.swift Sources/CapacityPrefs.swift Sources/CapacityTimeline.swift
  Sources/CapacityWidgetBuilder.swift Sources/CapacityWidgetWriter.swift Sources/CardParts.swift Sources/ClaudeCLI.swift
  Sources/ClaudeFiles.swift Sources/ClaudeInstall.swift Sources/ClaudeLocator.swift Sources/ClaudeLogin.swift Sources/ClaudeStatus.swift
  Sources/ClaudeStatusPoller.swift Sources/ClaudeStatusSetting.swift Sources/ClaudeUpdates.swift Sources/ClaudeWindow.swift
  Sources/Cleanup.swift Sources/ClQuick.swift Sources/ClQuickOpen.swift Sources/Config.swift Sources/CreditAlerts.swift
  Sources/Details.swift Sources/DirectTransport.swift Sources/Discovery.swift Sources/DiscoveryApp.swift Sources/Dock.swift
  Sources/DockBatcher.swift Sources/DockIconPanel.swift Sources/DockMenu.swift Sources/DockMenuAccounts.swift Sources/DockTile.swift
  Sources/DockTileApps.swift Sources/DockWriter.swift Sources/FileLock.swift Sources/FlowGate.swift Sources/FolderGuard.swift
  Sources/FolderKey.swift Sources/FolderRules.swift Sources/Folders.swift Sources/HistoryPrefs.swift Sources/IconDesigns.swift
  Sources/IconHostIntegrity.swift Sources/IconHostNotes.swift Sources/Installer.swift Sources/ISODateReader.swift Sources/JSONValue.swift
  Sources/Keychain.swift Sources/LauncherTypes.swift Sources/LegacyCleanup.swift Sources/LimitHistory.swift Sources/LimitJumpWords.swift
  Sources/LockedFields.swift Sources/Looks.swift
  Sources/ManagerOpen.swift Sources/MenuBar.swift Sources/MenuBarItems.swift Sources/MenuBarOrder.swift Sources/MenuBarSlots.swift
  Sources/Model.swift Sources/OldQuickChats.swift Sources/OpenClaude.swift Sources/Painter.swift
  Sources/PlainWords.swift Sources/PlanFacts.swift Sources/PluginProfile.swift Sources/Processes.swift Sources/ProcessRole.swift
  Sources/ProfileLED.swift Sources/ProfileShow.swift Sources/ProviderCapabilities.swift Sources/PublicSummaries.swift Sources/PublicSummariesWriter.swift
  Sources/Reader.swift Sources/ReaderMachine.swift Sources/Reading.swift Sources/Removal.swift Sources/Reply.swift Sources/Rules.swift
  Sources/SafeFiles.swift Sources/SafeRead.swift Sources/SharedReadings.swift Sources/SignInFiles.swift Sources/SignInHealth.swift
  Sources/SignInWindow.swift Sources/StatsScanner.swift Sources/StatusFace.swift Sources/StatusRecord.swift Sources/StatusStyles.swift
  Sources/Switch.swift Sources/SwitchFiles.swift Sources/SwitchGoal.swift Sources/SwitchLedger.swift Sources/SwitchLink.swift
  Sources/SwitchMarker.swift Sources/SwitchMenu.swift Sources/SwitchReceipt.swift Sources/SwitchSidebar.swift Sources/TaskRegistry.swift
  Sources/TileCountdown.swift Sources/ToolCatalog.swift Sources/ToolCollector.swift Sources/ToolMenuBar.swift Sources/ToolProfiles.swift
  Sources/ToolReading.swift Sources/ToolService.swift Sources/TrashWatch.swift
  Sources/UsageReplies.swift Sources/UsageSourceName.swift Sources/WaitingOnYou.swift
  Sources/WaitingTypes.swift Sources/WaitingViews.swift Sources/WeekReset.swift)

build_agent_program() {
  local out="$1" mods="$2" f widget_link=() kit_flags=() strip_link=(-Xlinker -dead_strip -Xlinker -dead_strip_dylibs)
  while IFS= read -r f; do widget_link+=("$f"); done < <(widget_modules_link "$mods")
  while IFS= read -r f; do kit_flags+=("$f"); done < <(app_link "$mods" "$usage_lib")
  # (compiled first and linked after, as the app is: the symbol file's line tables are read from the object, which must still be there)
  mkdir -p "$out/obj-agent" || return 1
  swiftc "${ship_flags[@]}" -gline-tables-only -swift-version 6 -target arm64-apple-macos13.0 -module-name UsageDockAgent -parse-as-library \
    -c -o "$out/obj-agent/UsageDockAgent.o" "$repo/Agent/AgentMain.swift" "${agent_sources[@]/#/$repo/}" -I "$mods/widget" -I "$mods" || return 1
  # (no Charts and no WidgetKit here: neither is the agent's)
  swiftc -target arm64-apple-macos13.0 -o "$out/UsageDock-agent" "$out/obj-agent/UsageDockAgent.o" "${widget_link[@]}" "${kit_flags[@]}" "${usage_link[@]}" \
    -framework AppKit -framework SwiftUI -framework Security -framework ServiceManagement -framework UserNotifications "${strip_link[@]}"
}
