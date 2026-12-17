# OpenAgentd review

Reviews each pull request with [OpenAgentd](https://openagentd.dev) and
posts the review as **openagentd[bot]**, as one comment that each new push
updates. The model runs in your workflow, on your provider key; you pay
your provider, nobody else.

## Setup

1. Install the [openagentd GitHub App](https://github.com/apps/openagentd)
   on the repository.
2. Add your provider's key as a repository (or organization) secret, for
   example `OPENROUTER_API_KEY`.
3. Add `.github/workflows/openagentd-review.yml`:

```yaml
name: OpenAgentd review
on:
  pull_request:
    types: [opened, synchronize, ready_for_review]
permissions:
  contents: read
  pull-requests: read
  id-token: write
concurrency:
  group: openagentd-review-${{ github.event.pull_request.number }}
  cancel-in-progress: true
jobs:
  review:
    if: ${{ !github.event.pull_request.draft }}
    runs-on: ubuntu-latest
    steps:
      - uses: openagentd/review-action@v1
        with:
          model: openrouter:<model>
        env:
          OPENROUTER_API_KEY: ${{ secrets.OPENROUTER_API_KEY }}
```

Each run's tokens and estimated cost are in the run's summary and in the
`openagentd-review-usage` artifact.

### Keep the provider and model private

Pass both from secrets and set `show-model: false`. The workflow file then
names no provider, and the comment, the run summary, the log and the usage
artifact name neither the model nor the provider.

```yaml
      - uses: openagentd/review-action@v1
        with:
          model: ${{ secrets.REVIEW_MODEL }}
          credentials: ${{ secrets.REVIEW_CREDENTIALS }}
          show-model: false
```

`REVIEW_CREDENTIALS` holds `NAME=value` lines, the variables your provider
reads, for example `OPENROUTER_API_KEY=…`. Only agentd gets them. With
`show-model: false`, a failed review's error is not shown either, because
it can name the provider; rerun with `true` to see it.

### Amazon Bedrock without a stored key

Put `AWS_ROLE_ARN=arn:aws:iam::<account>:role/<role>` and
`AWS_BEDROCK_REGION=<region>` in `credentials`. Each run trades the job's
OIDC token for temporary credentials of that role, valid for an hour. In
AWS, add the identity provider `token.actions.githubusercontent.com`
(audience `sts.amazonaws.com`) and let the role be assumed only by your
repository's pull request workflows:

```json
"Condition": {
  "StringEquals": {
    "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
    "token.actions.githubusercontent.com:sub": "repo:<owner>/<repo>:pull_request"
  }
}
```

Give the role only what the review needs: invoking your model, and
`bedrock:CallWithBearerToken`.

### Without the App

Skip step 1, set `pull-requests: write` instead of `read` and drop
`id-token: write`, and pass `github-token: ${{ secrets.GITHUB_TOKEN }}`.
The review then posts as github-actions[bot].

## Inputs

| Input | Default | |
|---|---|---|
| `model` | (required) | `<provider>:<model>` |
| `credentials` | | Provider variables as `NAME=value` lines, from a secret; `AWS_ROLE_ARN` gets temporary AWS credentials |
| `show-model` | `true` | `false` names no model or provider in the comment, summary, log or artifact |
| `instructions` | | Extra review instructions for this repository |
| `timeout` | `10m` | Longest a review may run |
| `max-diff-bytes` | `200000` | Larger diffs are not reviewed; the comment says so |
| `agentd-version` | `4.1.0` | The agentd release that runs the review |
| `github-token` | | Post with this token instead of as openagentd[bot] |

## What the reviewer can do

Only read the diff and write text. The diff comes from the API, so the
pull request's files are never checked out, and the agent runs in an empty
folder with every tool refused: no shell, no file access, no web. Text in
the diff is treated as data. Pull requests from forks are skipped, because
GitHub gives their workflows no secrets.

openagentd[bot]'s token comes from `github.openagentd.dev`, which checks
GitHub's signed proof that the request comes from a `pull_request`
workflow of this repository, and returns a token for this repository only
(pull requests: write, contents: read), valid for at most an hour. No code
and no model traffic goes there.
