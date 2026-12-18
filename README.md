# OpenAgentd review

Reviews each pull request with [OpenAgentd](https://openagentd.dev) and
posts it as **openagentd[bot]**: a comment-only pull request review (never
an approval), one per pushed commit, so the bot is listed under Reviewers
and GitHub marks reviews of older commits outdated. The model runs in your
workflow, on your provider key; you pay your provider, nobody else.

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

Each review opens with a verdict (**Ready to merge**, **Changes needed** or
**Needs a decision**) and a count of findings, then a short summary of the
change. Findings are grouped as **Must fix** and **Should fix**, with nits
collapsed; each gives the file and line, the problem and a fix. The verdict
is advice: the review is always posted as a comment. Its footer says
whether the review read the base branch or only the diff, and that it ran
no tests or CI. Use `instructions` to add your repository's own rules.

### Cost

Each review is one model call on your key. The action skips the call when
it would not tell you anything new:

- It waits `settle-seconds` (60) before reading the diff. With
  `cancel-in-progress`, as above, a burst of pushes is reviewed once, by
  the newest run.
- The diff is the same as in the bot's last review (a re-run, a label, an
  empty commit), unless `force` is true; see [Review again](#review-again).
- The bot has posted `max-reviews` (10) reviews on the pull request.
- Drafts are skipped by the job's `if`, and diffs over `max-diff-bytes`
  are not sent to the model.

### Review again

To have an unchanged diff reviewed again, for example after updating the
action, let re-adding the `openagentd-review` label ask for it. Add
`labeled` to the event types and set `force` for that label:

```yaml
on:
  pull_request:
    types: [opened, synchronize, ready_for_review, labeled]
concurrency:
  # Adding an unrelated label must not cancel a running review.
  group: openagentd-review-${{ github.event.pull_request.number }}-${{ github.event.action == 'labeled' && github.event.label.name != 'openagentd-review' && github.run_id || 'review' }}
  cancel-in-progress: true
# ...
      - uses: openagentd/review-action@v1
        with:
          model: openrouter:<model>
          force: ${{ github.event.action == 'labeled' && github.event.label.name == 'openagentd-review' }}
```

Remove the label and add it again. A forced review of an unchanged diff
edits the bot's last review instead of posting another, so `max-reviews`
does not stop it; it still costs a model call. Only people with triage or
write access can add labels.

### Review only on request

To review only when a maintainer asks, run on `labeled` alone and skip
other labels in the job's `if`:

```yaml
on:
  pull_request_target:
    types: [labeled]
# ...
jobs:
  review:
    if: ${{ github.event.label.name == 'openagentd-review' && !github.event.pull_request.draft }}
# ...
        with:
          force: true
          settle-seconds: 0
```

Adding the `openagentd-review` label starts a review. To review new
pushes, remove the label and add it again.

### Review pull requests from forks

GitHub gives `pull_request` runs from forks no secrets, so those pull
requests are skipped. To review them, run on `pull_request_target`
instead: GitHub then runs your base branch's workflow, with its secrets,
for every pull request, forks included.

```yaml
on:
  pull_request_target:
    types: [opened, synchronize, ready_for_review, labeled]
concurrency:
  # Adding an unrelated label must not cancel a running review.
  group: openagentd-review-${{ github.event.pull_request.number }}-${{ github.event.action == 'labeled' && github.event.label.name != 'openagentd-review' && github.run_id || 'review' }}
  cancel-in-progress: true
```

Keep the same `permissions` and job. **Never check out or run the pull
request's code in this workflow**: its secrets, and with `id-token: write`
an openagentd[bot] token that can write to pull requests, would then sit
beside code anyone can write. The action itself only reads the diff
through the API. The review is public and a pull request's text can steer
it, so keep `instructions` free of anything you would not publish.

A public repository may refuse to start `pull_request_target` runs until
an Actions policy allows them. If the run fails at startup, add a policy
in the repository's Actions settings that allows only
`pull_request_target` and only for this workflow file.

Anyone can open a pull request from a fork, and each review spends your
model budget, so `fork-reviews` decides which ones run:

- `trusted` (default): authors who are members, collaborators or earlier
  contributors (a commit in the repository). For anyone else a
  maintainer adds the `openagentd-review` label; only people with triage
  or write access can. The label stays, so later pushes are reviewed too;
  remove it to stop.
- `all`: every pull request from a fork.
- `off`: none.

### Keep the provider and model private

Pass both from secrets and set `show-model: false`. The workflow file then
names no provider, and the review, the run summary, the log and the usage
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
(audience `sts.amazonaws.com`) and let the role be assumed only by this
workflow file, run from your default branch (`pull_request_target`) or a
pull request (`pull_request`):

```json
"Condition": {
  "StringEquals": { "token.actions.githubusercontent.com:aud": "sts.amazonaws.com" },
  "StringLike": {
    "token.actions.githubusercontent.com:sub": "repo:<owner>/<repo>:*",
    "token.actions.githubusercontent.com:job_workflow_ref": [
      "<owner>/<repo>/.github/workflows/openagentd-review.yml@refs/heads/main",
      "<owner>/<repo>/.github/workflows/openagentd-review.yml@refs/pull/*/merge"
    ]
  }
}
```

Newer repositories put IDs in `sub` (`repo:<owner>@<owner-id>/<repo>@<repo-id>:*`);
`gh api repos/<owner>/<repo>/actions/oidc/customization/sub` shows which
form yours uses.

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
| `show-model` | `true` | `false` names no model or provider in the review, summary, log or artifact |
| `fork-reviews` | `trusted` | Which fork pull requests a `pull_request_target` run reviews: `trusted`, `all` or `off` |
| `instructions` | | Extra review instructions for this repository |
| `timeout` | `10m` | Longest a review may run |
| `max-diff-bytes` | `200000` | Larger diffs are not reviewed; the review says so |
| `settle-seconds` | `60` | Wait before reviewing, so a burst of pushes costs one review; `0` starts at once |
| `max-reviews` | `10` | Most reviews on one pull request; `0` for no limit |
| `force` | `false` | Review even if the diff is unchanged, editing the bot's last review; see [Review again](#review-again) |
| `read-code` | `true` | Let the reviewer read the base branch's files; see [What the reviewer can do](#what-the-reviewer-can-do) |
| `extra-dir` | | A folder of more files for the reviewer, copied to `.pr-extra/`; see [What the reviewer can do](#what-the-reviewer-can-do) |
| `agentd-version` | `4.2.0` | The agentd release that runs the review |
| `github-token` | | Post with this token instead of as openagentd[bot] |

## What the reviewer can do

Read the pull request's title, description and diff, and write text. The
reviewer also checks that the title and description match the change. The
diff comes from the API, so the pull request's own files are never checked
out. Text from the pull request is treated as data.

With `read-code` (on by default), the reviewer can also read the repository
as it was at the pull request's base commit: the callers of what changed,
its types and tests, and your AGENTS.md. Those files were merged by your
maintainers; the action removes `.git` and the repository's own agent
profiles and MCP servers from the copy. The agent then holds one tool,
`read`, and agentd refuses any path outside that copy, so it cannot reach
the provider key or the runner's files. It has no shell and no web. This
needs agentd 4.2.0 or later; with an older one the review reads the diff
alone, and the run's log says so. A review's footer says which it read.

In that mode the diff is not in the prompt. It is split into one file per
changed file in `.pr-diff/` in the copy, numbered rather than named after
the pull request's paths, and the prompt lists them with their status and
line counts. The reviewer reads the diffs it needs, so a large diff is not
sent again with every model call.

`extra-dir` adds a folder that an earlier step of your workflow filled, for
example the source a pull request pins. It is copied without `.git` to
`.pr-extra/` in the copy; describe it in `instructions`. Its files are data
to the reviewer, the same as the diff. Fetch it without running anything
from it: a `pull_request_target` job holds your secrets.

Pull requests from forks are skipped, because GitHub gives their
`pull_request` workflows no secrets; see [Review pull requests from
forks](#review-pull-requests-from-forks).

openagentd[bot]'s token comes from `github.openagentd.dev`, which checks
GitHub's signed proof that the request comes from a `pull_request` or
`pull_request_target` workflow of this repository, and returns a token for
this repository only
(pull requests: write, contents: read), valid for at most an hour. No code
and no model traffic goes there.
