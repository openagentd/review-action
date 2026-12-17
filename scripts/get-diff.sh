#!/usr/bin/env bash
# Fetches the pull request's diff through the API, so the PR's files are
# never checked out. Writes OUT_DIR/pr.diff, or OUT_DIR/too-large and the
# step output too-large=true when GitHub or MAX_BYTES refuses it.
#
# Env: GH_TOKEN (pull-requests: read), REPO, PR, OUT_DIR, MAX_BYTES.
set -euo pipefail

: "${GH_TOKEN:?}" "${REPO:?}" "${PR:?}" "${OUT_DIR:?}" "${MAX_BYTES:?}"
API="${GITHUB_API_URL:-https://api.github.com}"
mkdir -p "$OUT_DIR"

code="$(curl -sS --retry 3 -o "$OUT_DIR/pr.diff" -w '%{http_code}' \
  -H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.diff" \
  -H "X-GitHub-Api-Version: 2022-11-28" "$API/repos/$REPO/pulls/$PR")"

too_large() {
  echo "$1" >"$OUT_DIR/too-large"
  echo "too-large=true" >>"$GITHUB_OUTPUT"
  echo "::notice::$1"
}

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
