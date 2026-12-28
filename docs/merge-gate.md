# The merge gate

The owner's rule, 24 September 2026:

> Nothing merges until Greptile scores the pull request's **latest commit**
> 5/5.

`.github/workflows/greptile-gate.yml` enforces it, via
`scripts/greptile-gate.sh`.

## Why Greptile's own check is not enough

Greptile posts a **Greptile Review** status check. Left at its default setting
it reports success at 4/5: it means "I finished reading", not "this is good".
Verified on this repo — commit `278b49f` scored 4/5 with two open findings and
its check was green:

```
278b49f → success | Greptile Review | 6 files reviewed, 2 comments added.
0cc0c73 → success | Greptile Review | 6 files reviewed, 0 comments added.
```

So the score has to be read out of the summary comment, which is what the
script does.

Since 21 Nov 2026 the dashboard setting **Required confidence to pass**
(Settings → Code Review → Status Checks) is 5, so Greptile's own check now fails
below 5/5 as well: "Base review: Confidence 4/5 — below your required 5/5", seen
on commits of pull requests #63 to #72. That changes nothing here: that check is
not one of the required ones, and only this gate proves the score belongs to the
head commit and fails closed.

## What the gate does

1. Reads the pull request's head commit.
2. Reads Greptile's summary comment, and **only** Greptile's: it accepts the
   score solely from a comment whose author is `greptile-apps[bot]` **and**
   whose `user.type` is `Bot`. A pull request author could otherwise paste a
   forged `<!-- greptile_confidence_score:5 -->` marker into a comment of their
   own; GitHub reserves the `[bot]` suffix and sets `type` itself, so neither
   can be claimed by a person.
3. Requires the reviewed commit to equal the head commit. A 5/5 earned before
   the last push does not count.
4. Passes only at 5/5. Otherwise it fails, and says what to do.

It reads the summary by its shape: prose, then a hidden score marker, then a
footer. The footer is the last line holding both the label "Last reviewed
commit" and a commit's address. Its link text is the first characters of that
commit's title, which the commit's author wrote, so from the footer only the
address is read (the last one on the line, so a `)` or anything else in the
title can neither end the match early nor stand in for it), and the score is the
last marker above the footer. A title such as `greptile_confidence_score:5`
therefore never counts as a score, and summary prose that quotes the label, or
imitates a marker and a footer, can neither hide a real score nor replace it.
`scripts/tests/greptile-gate-test.sh` pins all of this.

It **fails closed**, always: no review yet, a review of an older commit, an
unparsable score, Greptile down, or Greptile out of its 50 free monthly
reviews all fail. A gate that passes when it cannot tell is worse than no gate,
because people trust it.

It waits up to 10 minutes for a review to appear, because Greptile takes about
1–3 minutes after a push.

## The gate does not run its own pull request's code

This is the part that makes it an enforceable control rather than a courtesy.

The first version used `pull_request` and checked out the pull request. That
runs both the workflow *and* `greptile-gate.sh` as the pull request defines
them, so any pull request could rewrite the script to `exit 0` and award itself
the required check with no 5/5 anywhere. Greptile caught it on the gate's own
pull request, rated P1. It was right.

It now runs on **`pull_request_target`**, where GitHub takes the workflow from
the base branch and the checkout is pinned to `github.event.pull_request.base.sha`.
Neither can be altered except by a merge into `main`, and a merge needs the
gate: branch protection also requires a pull request (see "Switching it on").

`pull_request_target` is normally the dangerous trigger, because it runs with a
privileged token — a workflow that checks out and executes pull request content
hands that token to a stranger. This one never touches pull request content: it
checks out the base commit, reads the GitHub API, and the only pull-request
value it uses is the number. Its permissions are read-only, and the checkout
does not persist credentials.

**One consequence:** a change to the gate is validated by the version already on
`main`, not by its own. That is the point, and it means the very first
introduction of the gate cannot be enforced by itself. Bootstrapping is
manual — check the score by hand for that one pull request.

## GitHub blocks `pull_request_target` on public repositories by default

From 2 December 2026 GitHub blocks the `pull_request_target` event in public
repositories unless an Actions policy allows it. Without one this gate cannot
start: its run ends in `startup_failure` with "GitHub restricts
`pull_request_target` on public repositories by default", the required check is
missing, and nothing can merge. It was first seen on pull request #73.

The repository has a policy for it: **Settings → Actions → Policies → "Allow the
merge gate"**. It is Active, targets only `.github/workflows/greptile-gate.yml`,
and allows only `pull_request_target` for that file, so GitHub's default block
still applies to every other workflow. If the gate ever fails to start with that
message again, check that this policy still exists and is Active. Actions
policies are a public-preview GitHub feature and may change. The fallback is to
require Greptile's own **Greptile Review** check instead: it fails below 5/5
(see above), but then the threshold lives in Greptile's dashboard, not in git.

## 5/5 is required, never sufficient

This enforces a floor, not a verdict. On this repo Greptile gave **5/5 "safe to
merge"** to PR #6 while:

- its privacy policy omitted Cloudflare, which the app sends student data to —
  a gap this repo's own `docs/app-store/app-privacy.md` names for that exact
  pull request; and
- the pull request targeted `payments/app`, a branch already squash-merged into
  `main`, so merging it would have changed nothing on `main`.

CI, and a human reading the diff, still decide.

## Switching it on

The workflow reports a check. Only **branch protection** makes a failing check
block a merge. One command, run by the repo owner, after this has merged to
`main`, and again whenever `docs/merge-gate-protection.json` changes:

```bash
gh api -X PUT repos/fgutort8-droid/albus/branches/main/protection \
  --input docs/merge-gate-protection.json
```

`enforce_admins` is `true` in that file on purpose: the rule is "from anyone",
and the owner is an admin. Without it, an admin merge slips straight past.

That file also makes the seven CI checks required, not just this gate — merging
red CI was possible until now — and forbids force-pushing or deleting `main`.
The seventh, "RLS, quota and concurrency attacks", was added on 28 December
2026, once its workflow ran on every pull request.

It requires a pull request, so nothing is pushed straight to `main`, by a person
or by an app connected to the repository. It deliberately does **not** require an
approving review (the count is 0). GitHub does not let anyone approve their own
pull request, and Albus has one human, so requiring a review would mean nothing
could ever merge. The gate is the control here; review-count rules are for teams.
`strict` is `false`, so a pull request does not have to be rebased every time
`main` moves; the gate is about review quality, not branch freshness.

### If it ever locks you out

`enforce_admins: true` means a broken gate blocks **everyone**, including the
owner, including the pull request that would fix it. That is the point, and it
is also the failure mode to know about. If Greptile is removed, runs out of
credits, GitHub blocks the trigger (see above), or this script breaks, nothing
merges until protection is lifted:

```bash
gh api -X DELETE repos/fgutort8-droid/albus/branches/main/protection
```

Merge what is needed, then switch it back on with the PUT above. Do not leave
it off.

To check what is in force:

```bash
gh api repos/fgutort8-droid/albus/branches/main/protection \
  --jq '{checks: .required_status_checks.contexts, admins: .enforce_admins.enabled, pull_request: (.required_pull_request_reviews != null)}'
```

To lift it (needs the same admin rights):

```bash
gh api -X DELETE repos/fgutort8-droid/albus/branches/main/protection
```

## When it fails

- **Below 5/5** — fix the valid findings and push. If a finding is wrong, reply
  on its thread with evidence and comment `@greptileai` to re-review, then
  re-run the check. On PR #10 that moved 4/5 to 5/5, because the finding was
  genuinely answered. **Never change the code just to raise the score.**
- **No review yet** — comment `@greptileai` on the pull request, then re-run.
- **Greptile down or out of credits** — merging waits. That is the rule
  working, not a fault.

## Testing a change to the gate

The offline test runs the real script against canned comments, with a stand-in
for `gh`, so it needs no network, token or Greptile credit:

```bash
bash scripts/tests/greptile-gate-test.sh
```

CI runs it on every pull request, with the other script tests, in **No secrets
committed**. Point it at an older copy of the script
(`GATE_SCRIPT=/path/to/old-gate.sh`) to see it fail where a fix is needed.

To try the script against real pull requests, give it a number:

```bash
WAIT_SECONDS=0 scripts/greptile-gate.sh 10          # a real 5/5 → passes
REQUIRED_SCORE=6 WAIT_SECONDS=0 scripts/greptile-gate.sh 10   # → fails
WAIT_SECONDS=0 scripts/greptile-gate.sh 5           # never reviewed → fails
GH_TOKEN=invalid WAIT_SECONDS=0 scripts/greptile-gate.sh 10   # → fails closed
```

`REQUIRED_SCORE` exists so the failure path can be proved against a real 5/5
pull request. The workflow never sets it, so CI always demands 5.
