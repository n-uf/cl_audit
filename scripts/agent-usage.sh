# Sourced by build.sh and Checks/run.sh (needs $repo): the agent-usage library the app's usage logic runs in (Vendor/AGENT_USAGE names its
# tag and the sha256 of its files; scripts/vendor.sh fetches the library when it is missing and checks it, so builds after the
# first need no network). Gives:
#
#   usage_dir      the folder holding libagent_usage.a, agent_usage.h and module.modulemap (Vendor/agent-usage-<tag>/)
#   usage_import   the swiftc flags that find `import AgentUsage`
#   usage_link     what links it into a program: the library and -lresolv (no framework: it reads no credential and links no TLS)
#   usage_ident    where it comes from, for the build's last line ("vendored <tag>", or "local <path> <sha256>")
#
# While AGENT_USAGE_LOCAL=<a folder with those three files> is set, that build is used instead of the vendored one, for a try
# before a tag exists (as CL_UI_LOCAL is for cl_ui): one loud line says so, nothing that gets committed changes, `vendor.sh --check`
# leaves the vendored library out meanwhile, build.sh refuses to install and scripts/release.sh to release.
#
# Linked into the app (the UsageDock binary, which is the agent too) and into the check programs, which compile the app's sources;
# never into the widget or the Dock tile plug-in.

if [ -n "${AGENT_USAGE_LOCAL:-}" ]; then
  usage_dir="$(cd "$AGENT_USAGE_LOCAL" 2>/dev/null && pwd)" || { echo "AGENT_USAGE_LOCAL=$AGENT_USAGE_LOCAL is not a folder" >&2; return 1; }
  for usage_f in libagent_usage.a agent_usage.h module.modulemap; do
    [ -f "$usage_dir/$usage_f" ] || { echo "AGENT_USAGE_LOCAL=$usage_dir is not a built agent-usage (no $usage_f)" >&2; return 1; }
  done
  usage_ident="local $usage_dir $(shasum -a 256 "$usage_dir/libagent_usage.a" | cut -d' ' -f1)"
  # said once, though a script sources this file in more than one shell
  if [ -z "${AGENT_USAGE_LOCAL_SAID:-}" ]; then echo "agent-usage: LOCAL ${usage_ident#local }" >&2; export AGENT_USAGE_LOCAL_SAID=1; fi
else
  [ -f "$repo/Vendor/AGENT_USAGE" ] || { echo "no Vendor/AGENT_USAGE" >&2; return 1; }
  read -r usage_tag _ < "$repo/Vendor/AGENT_USAGE"
  usage_dir="$repo/Vendor/agent-usage-$usage_tag"
  usage_ident="vendored $usage_tag"
  # (the caller has run `scripts/vendor.sh --check usage`: build.sh through its own --check, Checks/run.sh just before this)
  [ -f "$usage_dir/libagent_usage.a" ] || { echo "no $usage_dir/libagent_usage.a: run scripts/vendor.sh usage" >&2; return 1; }
fi
# The app calls the library's v2 exchange (AIUsage, Sources/UsageCore.swift): a library without it is found out here, in words, not as a page
# of unresolved names
grep -q 'au_v2_peek' "$usage_dir/agent_usage.h" \
  || { echo "agent-usage ($usage_ident) has no v2 calls, which this app needs: pin a tag that has them in Vendor/AGENT_USAGE, or point AGENT_USAGE_LOCAL at a build that does" >&2; return 1; }
usage_import=(-I "$usage_dir")
usage_link=("$usage_dir/libagent_usage.a" -lresolv)
