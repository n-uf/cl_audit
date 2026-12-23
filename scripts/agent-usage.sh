# Sourced by build.sh and Checks/run.sh after scripts/modules.sh (needs $repo and $modules_kit): agent-usage's library, in its consumer
# variant (the shared readings and the direct read), which the app's usage logic runs in. Vendor/AGENT_USAGE names its tag and the sha256
# of its files; scripts/vendor.sh fetches the library when it is missing and checks it, so builds after the first need no network. Gives:
#
#   usage_dir      the folder holding the library and its two headers (Vendor/agent-usage-<tag>/)
#   usage_lib      the library itself
#   usage_link     what links it into a program beside cl_kit's modules (app_link takes usage_lib): -lresolv (no framework: it reads no
#                  credential and links no TLS)
#   usage_ident    where it comes from, for the build's last line ("vendored <tag>", or "local <path> <sha256>")
#
# While AGENT_USAGE_LOCAL=<a folder with a built agent-usage> is set, that build is used instead of the vendored one, for a try before a tag
# exists: a release's assets (libagent_usage-mac-consumer.a and the headers), a checkout's dist/ (mac-consumer/ in it) or that folder
# itself. One loud line says so, nothing that gets committed changes, `vendor.sh --check` leaves the vendored library out meanwhile,
# build.sh refuses to install and scripts/release.sh to release.
#
# The app calls the library through cl_kit's AgentUsageExchange and AgentUsageDirect only, which are compiled against the kit's own copies of the
# headers: a library with other headers is refused here. Linked into the app (the UsageDock binary, which is the agent too) and into the
# check programs, which compile the app's sources; never into the widget, the Dock tile plug-in or the Dock icon host.

if [ -n "${AGENT_USAGE_LOCAL:-}" ]; then
  usage_dir="$(cd "$AGENT_USAGE_LOCAL" 2>/dev/null && pwd)" || { echo "AGENT_USAGE_LOCAL=$AGENT_USAGE_LOCAL is not a folder" >&2; return 1; }
  if [ -f "$usage_dir/libagent_usage-mac-consumer.a" ]; then usage_lib="$usage_dir/libagent_usage-mac-consumer.a"
  else
    [ ! -f "$usage_dir/mac-consumer/libagent_usage.a" ] || usage_dir="$usage_dir/mac-consumer"
    usage_lib="$usage_dir/libagent_usage.a"
  fi
  [ -f "$usage_lib" ] || { echo "AGENT_USAGE_LOCAL=$AGENT_USAGE_LOCAL holds no consumer library (libagent_usage-mac-consumer.a, or mac-consumer/libagent_usage.a)" >&2; return 1; }
  usage_ident="local $usage_dir $(shasum -a 256 "$usage_lib" | cut -d' ' -f1)"
  # said once, though a script sources this file in more than one shell
  if [ -z "${AGENT_USAGE_LOCAL_SAID:-}" ]; then echo "agent-usage: LOCAL ${usage_ident#local }" >&2; export AGENT_USAGE_LOCAL_SAID=1; fi
else
  [ -f "$repo/Vendor/AGENT_USAGE" ] || { echo "no Vendor/AGENT_USAGE" >&2; return 1; }
  read -r usage_tag _ < "$repo/Vendor/AGENT_USAGE"
  usage_dir="$repo/Vendor/agent-usage-$usage_tag"
  usage_lib="$usage_dir/libagent_usage.a"
  usage_ident="vendored $usage_tag"
  # (the caller has run `scripts/vendor.sh --check usage`: build.sh through its own --check, Checks/run.sh just before this)
  [ -f "$usage_lib" ] || { echo "no $usage_lib: run scripts/vendor.sh usage" >&2; return 1; }
fi
# (the kit holds agent_usage.h twice: AgentUsageExchange is compiled against CAgentUsageV2's copy, AgentUsageDirect against its own)
for usage_f in CAgentUsageV2/agent_usage.h CAgentUsageDirect/agent_usage.h CAgentUsageDirect/agent_usage_direct.h; do
  cmp -s "$usage_dir/${usage_f##*/}" "$modules_kit/$usage_f" \
    || { echo "agent-usage ($usage_ident): its ${usage_f##*/} isn't the one cl_kit ($modules_ident) is compiled against ($usage_f). Pin a tag of both that match in Vendor/, or point AGENT_USAGE_LOCAL and CL_KIT_LOCAL at two that do" >&2; return 1; }
done
usage_link=(-lresolv)
