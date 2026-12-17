#!/usr/bin/env bash
# Stands in for `agentd run` in test/run.sh: writes the environment it got
# to $FAKE_ENV_OUT, its prompt (the last argument) to $FAKE_PROMPT_OUT if
# set, its default profile (the system prompt's own part) to
# $FAKE_PROFILE_OUT if set, a review to the -o file, and a result naming the
# model on stdout, and names the model on stderr as a real error would.
set -euo pipefail
[ -z "${FAKE_PROMPT_OUT:-}" ] || printf '%s\n' "${!#}" >"$FAKE_PROMPT_OUT"
[ -z "${FAKE_PROFILE_OUT:-}" ] || cp "$OPENAGENTD_CONFIG_DIR/agents/openagentd.md" "$FAKE_PROFILE_OUT"
out="" model=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift ;;
    --model) model="$2"; shift ;;
  esac
  shift
done
env >"$FAKE_ENV_OUT"
echo "Looks fine." >"$out"
printf '{"session_id":"s","status":"ok","reply":"Looks fine.","error":"%s said hi","usage":{"prompt_tokens":3,"completion_tokens":2,"total_tokens":5,"estimated_cost_usd":null}}\n' "$model"
echo "provider error from $model" >&2
exit "${FAKE_EXIT:-0}"
