#!/usr/bin/env bash
# Fetches the pull request's diff through the API, so the PR's files are
# never checked out, and decides whether it is worth a model call. Writes
# OUT_DIR/pr.diff and OUT_DIR/diff.sha256, or OUT_DIR/too-large and the
# step output too-large=true when GitHub or MAX_BYTES refuses it, and the
# title and description (cut to DESCRIPTION_BYTES) to OUT_DIR/pr.md.
#
# Each review costs model tokens, so the step output skip=true stops the
# run when:
# - the pull request moved past HEAD_SHA while it waited SETTLE seconds
#   (with cancel-in-progress, a burst of pushes is reviewed once, by the
#   newest run);
# - the bot's latest review read this exact diff (a re-run, a label, an
#   empty commit), unless FORCE is true: then the review is written again
#   and post-review.sh edits that review in place;
# - the bot already posted MAX_REVIEWS reviews on the pull request (0: no
#   limit). A forced review of an unchanged diff adds no review, so the
#   limit does not stop it.
#
# Env: GH_TOKEN (pull-requests: read), REPO, PR, HEAD_SHA, OUT_DIR,
#      MAX_BYTES, SETTLE, MAX_REVIEWS, BOT_LOGIN, FORCE (default false).
set -euo pipefail

: "${GH_TOKEN:?}" "${REPO:?}" "${PR:?}" "${HEAD_SHA:?}" "${OUT_DIR:?}" "${MAX_BYTES:?}" "${BOT_LOGIN:?}"
SETTLE="${SETTLE:-0}" MAX_REVIEWS="${MAX_REVIEWS:-0}"
case "$SETTLE$MAX_REVIEWS" in *[!0-9]* | "")
  echo "::error::settle-seconds and max-reviews must be whole numbers."
  exit 1
  ;;
esac
API="${GITHUB_API_URL:-https://api.github.com}"
MARKER="<!-- openagentd-review -->"
mkdir -p "$OUT_DIR"

api() {
  curl -fsS --retry 3 -H "Authorization: Bearer ${GH_TOKEN}" -H "Accept: application/vnd.github+json" \
    -H "X-GitHub-Api-Version: 2022-11-28" "$@"
}
skip() {
  echo "skip=true" >>"$GITHUB_OUTPUT"
  echo "::notice::Skipped: $1"
  exit 0
}
too_large() {
  echo "$1" >"$OUT_DIR/too-large"
  echo "too-large=true" >>"$GITHUB_OUTPUT"
  echo "::notice::$1"
}

[ "$SETTLE" -eq 0 ] || sleep "$SETTLE"

code="$(curl -sS --retry 3 -o "$OUT_DIR/pr.diff" -w '%{http_code}' \
  -H "Authorization: Bearer ${GH_TOKEN}" -H "Accept: application/vnd.github.diff" \
  -H "X-GitHub-Api-Version: 2022-11-28" "$API/repos/$REPO/pulls/$PR")"

case "$code" in
  200)
    size="$(wc -c <"$OUT_DIR/pr.diff" | tr -d ' ')"
    if [ "$size" -gt "$MAX_BYTES" ]; then
      too_large "The diff is $size bytes, over this repository's limit of $MAX_BYTES (max-diff-bytes)."
    fi
    ;;
  406)
    too_large "GitHub does not serve a diff this large through its API."
    ;;
  403 | 404)
    echo "::error::Could not read the pull request's diff ($code). Give the workflow 'pull-requests: read'."
    exit 1
    ;;
  *)
    echo "::error::Could not read the pull request's diff (HTTP $code)."
    exit 1
    ;;
esac

# Read after the diff: if the head still matches, the diff is that commit's.
pr="$(api "$API/repos/$REPO/pulls/$PR")"
head="$(jq -r '.head.sha' <<<"$pr")"
[ "$head" = "$HEAD_SHA" ] || skip "the pull request moved past ${HEAD_SHA:0:7}; the newer push is reviewed by its own run."
DESCRIPTION_BYTES=8000
jq -r '"Title: \(.title // "")\n\n\((.body // "") | if test("\\S") then . else "(no description)" end)"' <<<"$pr" |
  head -c "$DESCRIPTION_BYTES" >"$OUT_DIR/pr.md"
[ ! -f "$OUT_DIR/too-large" ] || exit 0

hash="$( (sha256sum 2>/dev/null || shasum -a 256) <"$OUT_DIR/pr.diff" | cut -d' ' -f1)"
echo "$hash" >"$OUT_DIR/diff.sha256"

reviews="[]" page=1
while :; do
  got="$(api "$API/repos/$REPO/pulls/$PR/reviews?per_page=100&page=$page")"
  reviews="$(jq -s 'add' <(printf '%s' "$reviews") <(printf '%s' "$got"))"
  [ "$(jq length <<<"$got")" -eq 100 ] || break
  page=$((page + 1))
done
mine="$(jq --arg login "$BOT_LOGIN" --arg m "$MARKER" \
  '[.[] | select(.user.login == $login and ((.body // "") | startswith($m)))]' <<<"$reviews")"
if jq -e --arg tag "<!-- openagentd-diff: $hash -->" 'length > 0 and (.[-1].body | contains($tag))' <<<"$mine" >/dev/null; then
  [ "${FORCE:-false}" != true ] || exit 0
  skip "the diff is unchanged since the last review."
fi
count="$(jq length <<<"$mine")"
if [ "$MAX_REVIEWS" -gt 0 ] && [ "$count" -ge "$MAX_REVIEWS" ]; then
  skip "this pull request already has $count reviews, the limit (max-reviews)."
fi
