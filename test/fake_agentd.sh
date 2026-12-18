#!/usr/bin/env bash
# Stands in for `agentd` in test/run.sh. `--version` prints
# $FAKE_VERSION (default 4.1.0). `run` writes the environment it got to
# $FAKE_ENV_OUT, its prompt (the last argument) to $FAKE_PROMPT_OUT if set,
# its workspace (-C) to $FAKE_WORKSPACE_OUT if set, its default profile (the
# system prompt's own part) to $FAKE_PROFILE_OUT and its settings.yaml to
# $FAKE_SETTINGS_OUT if set, a review ($FAKE_REPLY, default "Looks fine.")
# to the -o file, and a result naming the model on stdout, and names the
# model on stderr as a real error would.
set -euo pipefail
if [ "${1:-}" = --version ]; then
  echo "agentd v${FAKE_VERSION:-4.1.0}"
  exit 0
fi
[ -z "${FAKE_PROMPT_OUT:-}" ] || printf '%s\n' "${!#}" >"$FAKE_PROMPT_OUT"
[ -z "${FAKE_PROFILE_OUT:-}" ] || cp "$OPENAGENTD_CONFIG_DIR/agents/openagentd.md" "$FAKE_PROFILE_OUT"
[ -z "${FAKE_SETTINGS_OUT:-}" ] || cp "$OPENAGENTD_CONFIG_DIR/settings.yaml" "$FAKE_SETTINGS_OUT"
out="" model=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift ;;
    --model) model="$2"; shift ;;
    -C) [ -z "${FAKE_WORKSPACE_OUT:-}" ] || echo "$2" >"$FAKE_WORKSPACE_OUT"; shift ;;
  esac
  shift
done
env >"$FAKE_ENV_OUT"
printf '%s\n' "${FAKE_REPLY:-Looks fine.}" >"$out"
printf '{"session_id":"s","status":"ok","reply":"Looks fine.","error":"%s said hi","usage":{"prompt_tokens":3,"completion_tokens":2,"total_tokens":5,"estimated_cost_usd":null}}\n' "$model"
echo "provider error from $model" >&2
exit "${FAKE_EXIT:-0}"
