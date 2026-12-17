#!/usr/bin/env bash
# Posts the review on the pull request as one comment, updated in place on
# later pushes, and writes tokens and cost to the job summary.
#
# Env: REPO (owner/name), PR (number), OUT_DIR (holds review.md and
#      result.json, or too-large), MODEL, SHOW_MODEL (default true; false
#      leaves the model out of the comment and the summary), and what
#      bot-token.sh reads.
set -euo pipefail

: "${REPO:?}" "${PR:?}" "${OUT_DIR:?}" "${MODEL:?}"
[ "${SHOW_MODEL:-true}" != false ] || MODEL=""
API="${GITHUB_API_URL:-https://api.github.com}"
MARKER="<!-- openagentd-review -->"
here="$(dirname "$0")"

if [ -n "${GITHUB_TOKEN_INPUT:-}" ]; then BOT_LOGIN="github-actions[bot]"; else BOT_LOGIN="openagentd[bot]"; fi
TOKEN="$(bash "$here/bot-token.sh")"

api() {
  curl -fsS --retry 3 -H "Authorization: Bearer $TOKEN" -H "Accept: application/vnd.github+json" \
    -H "X-GitHub-Api-Version: 2022-11-28" "$@"
}

if [ -f "$OUT_DIR/too-large" ]; then
  review="Not reviewed: $(cat "$OUT_DIR/too-large")"
elif [ -s "$OUT_DIR/review.md" ]; then
  review="$(cat "$OUT_DIR/review.md")"
else
  echo "::error::The review is empty; see the Review step." >&2
  exit 1
fi
# The opaque touch icon reads on GitHub's light and dark themes. The
# favicon PNG has a transparent "A" that vanishes on dark, and favicon.svg
# follows the OS colour scheme, not GitHub's theme.
LOGO='<a href="https://openagentd.dev"><img src="https://openagentd.dev/apple-touch-icon.png" width="14" height="14" alt="OpenAgentd" align="top"></a>'
body="$(jq -n --arg marker "$MARKER" --arg model "$MODEL" --arg review "$review" --arg logo "$LOGO" '
  {body: ($marker + "\n" + $review + "\n\n<sub>" + $logo + " Reviewed by [OpenAgentd](https://openagentd.dev)" +
    (if $model == "" then "" else " with `" + $model + "`" end) + ". Updated on each push.</sub>")}')"

# The marker alone is not proof: anyone can write it in a comment. Only a
# comment from the bot is updated.
existing="$(api "$API/repos/$REPO/issues/$PR/comments?per_page=100" |
  jq -r --arg m "$MARKER" --arg login "$BOT_LOGIN" \
    '[.[] | select(.user.login == $login and (.body | startswith($m)))][0].id // empty')"

if [ -n "$existing" ]; then
  api -X PATCH "$API/repos/$REPO/issues/comments/$existing" -d "$body" >/dev/null
else
  api -X POST "$API/repos/$REPO/issues/$PR/comments" -d "$body" >/dev/null
fi

if [ -n "${GITHUB_STEP_SUMMARY:-}" ] && [ -s "$OUT_DIR/result.json" ]; then
  jq -r --arg model "$MODEL" '
    .usage as $u | (if $model == "" then "" else "Model | " end) as $h | (if $model == "" then "" else "`\($model)` | " end) as $m |
    "### OpenAgentd review\n\n| \($h)Prompt tokens | Completion tokens | Total tokens | Estimated cost |\n|" +
    (if $model == "" then "" else "---|" end) + "---:|---:|---:|---:|\n" +
    "| \($m)\($u.prompt_tokens) | \($u.completion_tokens) | \($u.total_tokens) | " +
    (if $u.estimated_cost_usd == null then "unknown" else "$\($u.estimated_cost_usd * 10000 | round / 10000)" end) + " |"
  ' "$OUT_DIR/result.json" >>"$GITHUB_STEP_SUMMARY"
fi
