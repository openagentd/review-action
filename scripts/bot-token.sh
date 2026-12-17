#!/usr/bin/env bash
# Prints a token to post with, and masks it in the log. Without
# GITHUB_TOKEN_INPUT, trades the job's OIDC token for an openagentd[bot]
# token for this repository at TOKEN_SERVICE.
#
# Env: GITHUB_TOKEN_INPUT (optional), TOKEN_SERVICE, and the runner's
#      ACTIONS_ID_TOKEN_REQUEST_URL / ACTIONS_ID_TOKEN_REQUEST_TOKEN.
set -euo pipefail

if [ -n "${GITHUB_TOKEN_INPUT:-}" ]; then
  printf '%s' "$GITHUB_TOKEN_INPUT"
  exit 0
fi

if [ -z "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ]; then
  echo "::error::To post as openagentd[bot], give the workflow 'id-token: write'. Or set the github-token input to post as github-actions[bot]." >&2
  exit 1
fi

oidc="$(curl -fsS --retry 3 -H "Authorization: Bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
  "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=openagentd" | jq -r '.value // empty')"
[ -n "$oidc" ] || {
  echo "::error::GitHub gave this job no OIDC token." >&2
  exit 1
}
echo "::add-mask::$oidc" >&2

response="$(curl -sS --retry 3 -X POST -H "Authorization: Bearer $oidc" -w '\n%{http_code}' "${TOKEN_SERVICE:?}")"
code="${response##*$'\n'}"
body="${response%$'\n'*}"
token="$(jq -r '.token // empty' <<<"$body" 2>/dev/null || true)"
if [ "$code" = 200 ] && [ -n "$token" ]; then
  echo "::add-mask::$token" >&2
  printf '%s' "$token"
  exit 0
fi

error="$(jq -r '.error // empty' <<<"$body" 2>/dev/null || true)"
case "$error" in
  app_not_installed) hint="Install the openagentd GitHub App on this repository: https://github.com/apps/openagentd" ;;
  permission_not_granted) hint="Accept the openagentd App's requested permissions in this repository's or organization's settings." ;;
  event_not_allowed) hint="openagentd[bot] posts only from pull_request and pull_request_target workflows." ;;
  rate_limited) hint="Too many requests; the next push will try again." ;;
  *) hint="The token service answered HTTP $code${error:+ ($error)}." ;;
esac
echo "::error::Could not get an openagentd[bot] token. $hint" >&2
exit 1
