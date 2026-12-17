#!/usr/bin/env bash
# Puts the pull request's base commit, the code before the change, in
# BASE_DIR for the reviewer to read. Maintainers merged every file there;
# nothing from the pull request's head is written to disk. Only the files
# are kept: .git goes (so no token or remote stays behind), and so do the
# repository's own agent profiles and MCP servers, which would otherwise
# replace the reviewer's instructions or tools. Its AGENTS.md stays: those
# are the repository's conventions, which the review should follow.
#
# On failure it warns, removes BASE_DIR and exits 0: the review then reads
# the diff alone.
#
# Env: GH_TOKEN (contents: read), REPO, BASE_SHA, BASE_DIR,
#      GITHUB_SERVER_URL (default https://github.com).
set -euo pipefail

: "${GH_TOKEN:?}" "${REPO:?}" "${BASE_SHA:?}" "${BASE_DIR:?}"
SERVER="${GITHUB_SERVER_URL:-https://github.com}"
here="$(dirname "$0")"

# No checkout when the agent could not read it anyway.
if ! why="$(bash "$here/can-read.sh")"; then
  echo "::notice::$why"
  exit 0
fi

fail() {
  echo "::warning::Could not get the base branch ($1); the review reads the diff alone. A private repository needs 'contents: read'."
  rm -rf "$BASE_DIR" "$BASE_DIR.err"
  exit 0
}

mkdir -p "$BASE_DIR"
git -C "$BASE_DIR" init -q || fail "git init"
# The token goes in a header for this command only, never into .git/config.
auth="AUTHORIZATION: basic $(printf 'x-access-token:%s' "$GH_TOKEN" | base64 | tr -d '\n')"
GIT_LFS_SKIP_SMUDGE=1 git -C "$BASE_DIR" -c http.extraheader="$auth" \
  fetch -q --depth 1 --no-tags "$SERVER/$REPO.git" "$BASE_SHA" 2>"$BASE_DIR.err" || fail "fetch: $(tail -1 "$BASE_DIR.err")"
GIT_LFS_SKIP_SMUDGE=1 git -C "$BASE_DIR" -c advice.detachedHead=false checkout -q FETCH_HEAD || fail "checkout"
rm -rf "$BASE_DIR/.git" "$BASE_DIR/.agents/agents" "$BASE_DIR/.agents/mcp.json" "$BASE_DIR.err"
echo "Base ${BASE_SHA:0:7}: $(find "$BASE_DIR" -type f | wc -l | tr -d ' ') files."
