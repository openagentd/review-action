#!/usr/bin/env bash
# Posts the review as a comment-only pull request review (never an
# approval), attached to the commit whose diff was read, and writes tokens
# and cost to the job summary. One review per commit: a re-run on the same
# commit edits it, and GitHub marks reviews of older commits outdated. With
# FORCE=true, a review of the same diff as the bot's latest review edits
# that review too. The bot's issue comment from earlier versions is deleted
# once the review is up.
#
# Env: REPO (owner/name), PR (number), HEAD_SHA (the reviewed commit),
#      OUT_DIR (holds review.md and result.json, or too-large), MODEL,
#      SHOW_MODEL (default true; false leaves the model out of the review
#      and the summary), FORCE (default false), and what bot-token.sh reads.
set -euo pipefail

: "${REPO:?}" "${PR:?}" "${HEAD_SHA:?}" "${OUT_DIR:?}" "${MODEL:?}"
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

# Like api, but prints the HTTP status and leaves the response in $1.
api_code() {
  local out="$1"
  shift
  curl -sS --retry 3 -o "$out" -w '%{http_code}' -H "Authorization: Bearer ${TOKEN}" \
    -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28" "$@"
}

# Every page of a list endpoint, as one JSON array.
api_all() {
  local page=1 out="[]" got
  while :; do
    got="$(api "$1?per_page=100&page=$page")"
    out="$(jq -s 'add' <(printf '%s' "$out") <(printf '%s' "$got"))"
    [ "$(jq length <<<"$got")" -eq 100 ] || break
    page=$((page + 1))
  done
  printf '%s' "$out"
}

# A write whose refusal is explained, not just curl's status line.
write() {
  local method="$1" url="$2" data="$3" resp code
  resp="$(mktemp)"
  code="$(api_code "$resp" -X "$method" "$url" -d "$data")"
  case "$code" in
    2??) rm -f "$resp" ;;
    *)
      echo "::error::GitHub refused to post the review (HTTP $code: $(jq -r '.message // empty' "$resp" 2>/dev/null)). With github-token, the workflow needs 'pull-requests: write'." >&2
      rm -f "$resp"
      exit 1
      ;;
  esac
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
LOGO='<a href="https://openagentd.dev"><img src="https://openagentd.dev/apple-touch-icon.png" width="14" height="14" alt="OpenAgentd" align="texttop"></a>'
# The diff's hash lets get-diff.sh skip a model call when nothing changed.
tag=""
[ ! -s "$OUT_DIR/diff.sha256" ] || tag="<!-- openagentd-diff: $(cat "$OUT_DIR/diff.sha256") -->"
# run-review.sh leaves read-code when the agent could read the base branch.
read="the diff only"
[ ! -f "$OUT_DIR/read-code" ] || read="the diff and the base branch"
body="$(jq -n --arg marker "$MARKER" --arg tag "$tag" --arg model "$MODEL" --arg review "$review" --arg logo "$LOGO" --arg read "$read" '
  $marker + "\n" + (if $tag == "" then "" else $tag + "\n" end) + $review +
    "\n\n<sub>Reviewed by " + $logo + " [OpenAgentd](https://openagentd.dev)" +
    (if $model == "" then "" else " with `" + $model + "`" end) +
    " from " + $read + "; tests and CI not run.</sub>"')"

# The marker alone is not proof: anyone can write it. Only the bot's own
# reviews and comments are edited or deleted.
mine="$(api_all "$API/repos/$REPO/pulls/$PR/reviews" | jq --arg m "$MARKER" --arg login "$BOT_LOGIN" \
  '[.[] | select(.user.login == $login and ((.body // "") | startswith($m)))]')"
existing="$(jq -r --arg sha "$HEAD_SHA" '[.[] | select(.commit_id == $sha)][0].id // empty' <<<"$mine")"
if [ -z "$existing" ] && [ "${FORCE:-false}" = true ] && [ -n "$tag" ]; then
  existing="$(jq -r --arg tag "$tag" 'if length > 0 and (.[-1].body | contains($tag)) then .[-1].id else empty end' <<<"$mine")"
fi

if [ -n "$existing" ]; then
  write PUT "$API/repos/$REPO/pulls/$PR/reviews/$existing" "$(jq -n --argjson b "$body" '{body: $b}')"
else
  write POST "$API/repos/$REPO/pulls/$PR/reviews" \
    "$(jq -n --argjson b "$body" --arg sha "$HEAD_SHA" '{body: $b, event: "COMMENT", commit_id: $sha}')"
fi

api_all "$API/repos/$REPO/issues/$PR/comments" |
  jq -r --arg m "$MARKER" --arg login "$BOT_LOGIN" '.[] | select(.user.login == $login and (.body | startswith($m))) | .id' |
  while read -r id; do
    api -X DELETE "$API/repos/$REPO/issues/comments/$id" >/dev/null || echo "::warning::Could not delete the earlier review comment $id."
  done

if [ -n "${GITHUB_STEP_SUMMARY:-}" ] && [ -s "$OUT_DIR/result.json" ]; then
  jq -r --arg model "$MODEL" '
    .usage as $u | (if $model == "" then "" else "Model | " end) as $h | (if $model == "" then "" else "`\($model)` | " end) as $m |
    "### OpenAgentd review\n\n| \($h)Prompt tokens | Completion tokens | Total tokens | Estimated cost |\n|" +
    (if $model == "" then "" else "---|" end) + "---:|---:|---:|---:|\n" +
    "| \($m)\($u.prompt_tokens) | \($u.completion_tokens) | \($u.total_tokens) | " +
    (if $u.estimated_cost_usd == null then "unknown" else "$\($u.estimated_cost_usd * 10000 | round / 10000)" end) + " |"
  ' "$OUT_DIR/result.json" >>"$GITHUB_STEP_SUMMARY"
fi
