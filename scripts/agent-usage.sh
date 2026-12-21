# Sourced by build.sh and Checks/run.sh (needs $repo): the agent-usage library the app's usage logic runs in (Vendor/AGENT_USAGE names its
# tag and the sha256 of its files; scripts/vendor.sh fetches the library when it is missing and checks it, so builds after the
# first need no network). Gives:
#
#   usage_dir      the folder holding libagent_usage.a, agent_usage.h and module.modulemap (Vendor/agent-usage-<tag>/)
#   usage_import   the swiftc flags that find `import AgentUsage`
#   usage_link     what links it into a program: the library and -lresolv (no framework: it reads no credential and links no TLS)
#
# Linked into the app (the UsageDock binary, which is the agent too) and into the check programs, which compile the app's sources;
# never into the widget or the Dock tile plug-in.

[ -f "$repo/Vendor/AGENT_USAGE" ] || { echo "no Vendor/AGENT_USAGE" >&2; return 1; }
read -r usage_tag _ < "$repo/Vendor/AGENT_USAGE"
usage_dir="$repo/Vendor/agent-usage-$usage_tag"
# (the caller has run `scripts/vendor.sh --check usage`: build.sh through its own --check, Checks/run.sh just before this)
[ -f "$usage_dir/libagent_usage.a" ] || { echo "no $usage_dir/libagent_usage.a: run scripts/vendor.sh usage" >&2; return 1; }
usage_import=(-I "$usage_dir")
usage_link=("$usage_dir/libagent_usage.a" -lresolv)
