#!/usr/bin/env bash
# Trades the job's OIDC token for temporary AWS credentials of ROLE_ARN
# (STS AssumeRoleWithWebIdentity), so no AWS key is stored in the
# repository. Prints AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY and
# AWS_SESSION_TOKEN as NAME=value lines and masks each value in the log.
#
# Env: ROLE_ARN, STS_URL (default the global STS endpoint), GITHUB_RUN_ID,
#      and the runner's ACTIONS_ID_TOKEN_REQUEST_URL / _TOKEN.
set -euo pipefail

: "${ROLE_ARN:?}"
STS_URL="${STS_URL:-https://sts.amazonaws.com/}"

if [ -z "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ]; then
  echo "::error::AWS_ROLE_ARN needs the workflow's 'id-token: write' permission." >&2
  exit 1
fi
oidc="$(curl -fsS --retry 3 -H "Authorization: Bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
  "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=sts.amazonaws.com" | jq -r '.value // empty')"
[ -n "$oidc" ] || {
  echo "::error::GitHub gave this job no OIDC token." >&2
  exit 1
}
echo "::add-mask::$oidc" >&2

# The request is unsigned: the OIDC token is the proof. The form body keeps
# it out of URLs and logs.
xml="$(curl -sS --retry 3 -X POST "$STS_URL" \
  --data-urlencode "Action=AssumeRoleWithWebIdentity" --data-urlencode "Version=2011-06-15" \
  --data-urlencode "RoleArn=$ROLE_ARN" --data-urlencode "RoleSessionName=openagentd-review-${GITHUB_RUN_ID:-local}" \
  --data-urlencode "DurationSeconds=3600" --data-urlencode "WebIdentityToken=$oidc")"

creds="$(python3 -c '
import sys, xml.etree.ElementTree as ET
root = ET.fromstring(sys.stdin.read())
def find(tag):
    el = next((e for e in root.iter() if e.tag.rsplit("}", 1)[-1] == tag), None)
    return el.text if el is not None and el.text else ""
code = find("Code")
if code:
    sys.exit("error=" + code)
for name, tag in (("AWS_ACCESS_KEY_ID", "AccessKeyId"), ("AWS_SECRET_ACCESS_KEY", "SecretAccessKey"), ("AWS_SESSION_TOKEN", "SessionToken")):
    value = find(tag)
    if not value:
        sys.exit("error=no " + tag)
    print(name + "=" + value)
' <<<"$xml" 2>&1)" || {
  # Only the AWS error code: its message can name the account and role.
  echo "::error::AWS refused the role (${creds#error=}). Check the role's trust policy allows this repository's ${GITHUB_EVENT_NAME:-pull_request} workflows." >&2
  exit 1
}
while IFS= read -r line; do echo "::add-mask::${line#*=}" >&2; done <<<"$creds"
printf '%s\n' "$creds"
