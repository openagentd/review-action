#!/usr/bin/env bash
# Decides whether this run reviews. Writes skip=true to GITHUB_OUTPUT when
# it does not.
#
# pull_request: branch PRs only; GitHub gives fork runs no secrets.
# pull_request_target: the base branch's workflow, with secrets, for every
# PR. Fork PRs follow FORK_REVIEWS, because anyone can open one and each
# review spends the owner's model budget:
#   trusted  authors who are OWNER, MEMBER, COLLABORATOR or CONTRIBUTOR
#            (has a commit in the repository), or PRs carrying the
#            openagentd-review label, which only people with triage or
#            write access can add
#   all      every fork PR
#   off      none
# Label names compare case-insensitively, as GitHub and workflow
# expressions do.
#
# Env: EVENT, ACTION, HEAD_REPO, BASE_REPO, AUTHOR_ASSOCIATION, LABEL (the
# label just added), PR_LABELS (JSON array of names), FORK_REVIEWS.
set -euo pipefail

LABEL_NAME=openagentd-review
skip() {
  [ -n "$1" ] && echo "::notice::Skipped: $1"
  echo "skip=true" >>"$GITHUB_OUTPUT"
  exit 0
}

case "$EVENT" in
  pull_request | pull_request_target) ;;
  *)
    echo "::error::OpenAgentd review runs on pull_request or pull_request_target only (this run: $EVENT)."
    exit 1
    ;;
esac
case "${FORK_REVIEWS:-trusted}" in
  trusted | all | off) ;;
  *)
    echo "::error::fork-reviews must be trusted, all or off (got ${FORK_REVIEWS})."
    exit 1
    ;;
esac

# Adding any other label is not a reason to review again.
if [ "${ACTION:-}" = labeled ] && [ "$(printf '%s' "${LABEL:-}" | tr '[:upper:]' '[:lower:]')" != "$LABEL_NAME" ]; then
  skip ""
fi
[ "$HEAD_REPO" = "$BASE_REPO" ] && exit 0

if [ "$EVENT" = pull_request ]; then
  skip "pull requests from forks get no secrets on the pull_request event. Use pull_request_target to review them (see the action's README)."
fi
case "${FORK_REVIEWS:-trusted}" in
  all) exit 0 ;;
  off) skip "fork-reviews is off." ;;
esac
case "${AUTHOR_ASSOCIATION:-}" in
  OWNER | MEMBER | COLLABORATOR | CONTRIBUTOR) exit 0 ;;
esac
if printf '%s' "${PR_LABELS:-[]}" | jq -e --arg l "$LABEL_NAME" 'map(ascii_downcase) | index($l) != null' >/dev/null 2>&1; then
  exit 0
fi
skip "a first-time contributor's pull request from a fork. A maintainer can add the $LABEL_NAME label to review it."
