#!/usr/bin/env bash
# Exits 0 when the agentd at AGENTD (default `agentd`) can hold the reviewer
# to `read` inside its workspace: it removes the other tools from the agent
# (tools.remove) and refuses file paths outside the workspace
# (permissions.workspace_only). Otherwise prints why and exits 1.
set -euo pipefail

# The first agentd release with both. Empty until it ships, so that no agentd
# gets `read` before then.
READ_MIN_AGENTD=""

version="$("${AGENTD:-agentd}" --version 2>/dev/null | sed -n 's/^agentd v//p')"
if [ -n "$READ_MIN_AGENTD" ] && [ -n "$version" ] &&
  [ "$(printf '%s\n%s\n' "$READ_MIN_AGENTD" "$version" | sort -V | head -1)" = "$READ_MIN_AGENTD" ]; then
  exit 0
fi
echo "agentd ${version:-?} cannot keep file reads inside the repository; the review reads the diff alone."
exit 1
