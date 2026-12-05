# Advisory review: PR #139, second-review turn cap raised to 40

Reviewed commit: `a03bef65d743cff481df4775f8a0e462bb977263`, "ci: raise the second review's turn cap from 20 to 40 (#139)", 2026-12-03.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It is a static read of the commit and the tree at origin/main `e6b98f94`; no build or test was run for it. `.github/workflows/claude-second-review.yml`, `.github/workflows/claude-review.yml` and the cited lines of `scripts/check-workflows.sh` are unchanged between `a03bef6` and origin/main, so those line numbers hold at both. `.github/workflows/ci.yml` gained lines after `a03bef6`, so its citations are origin/main numbers.

## Summary

The commit changes one line: `.github/workflows/claude-second-review.yml:169` goes from `--max-turns 20` to `--max-turns 40`. Nothing else in the file changed. The stated reason is that the second review hit its 20-turn cap twice on #135, a large redaction PR, and posted nothing, so the PR never got its follow-up review.

What the number controls: it is the ceiling on model turns for one run of the second review, which runs on `claude-opus-5-5` (`.github/workflows/claude-second-review.yml:168`) against `secrets.CLAUDE_CODE_OAUTH_TOKEN` (`claude-second-review.yml:136`), not against the GitHub token. The run can call only `gh pr comment`, `gh pr diff`, `gh pr view` and the inline-comment MCP tool (`claude-second-review.yml:170`), so a longer run cannot write to the repo; it spends model tokens and GitHub API calls.

On cost: the cap is a ceiling, not a target. A review that finishes in 12 turns costs the same at 40 as at 20. The worst case doubles the number of turns, and because each turn re-sends the conversation, cumulative input tokens for a run that uses all 40 turns are more than double the 20-turn figure. The spend is bounded per PR only for runs that post something: the gate posts a marker before the review starts and every later push skips on it (`claude-second-review.yml:69-73, 115-121`), and the concurrency group serialises the gates per PR (`claude-second-review.yml:40-42`), so at most one run is live at a time. A run that hits the cap having posted nothing releases the marker (`claude-second-review.yml:198-201`), and the next push starts another full run; the commit's own #135 case hit the cap twice that way. So the worst case is one 40-turn run per push until one posts, not one per PR.

On timeout: the job sets no `timeout-minutes` (`claude-second-review.yml:30-47`). GitHub's default is six hours, the limit ci.yml's own comments cite (`ci.yml:47-48`), and every job in `ci.yml` that sets one sets a shorter one (`ci.yml:50, 102, 114, 131, 149, 208`). Doubling the turns doubles the worst-case wall clock, so the raise moves the run closer to a limit that nothing in this workflow bounds.

On token permissions: unchanged. The `permissions:` block (`claude-second-review.yml:43-47`) is contents read, pull-requests write, id-token write and actions read, and `--max-turns` adds no scope. The model call does not use the GitHub token, so the extra turns spend subscription usage, not GitHub access. What does change is duration: the run holds `pull-requests: write` longer and can make more `gh` calls within the same token's hourly request limit.

## Correctness risks

1. **A capped run that left inline comments counts as the PR's second review.** The release step treats any bot review submitted after the marker as output (`claude-second-review.yml:195-196`) and keeps the marker when that count is above zero (`claude-second-review.yml:198-202`). The prompt asks for one top-level comment headed "Second review" as the verdict (`claude-second-review.yml:166`). A run that posts inline comments and then runs out of turns before the verdict leaves reviews above zero, so the marker stays and the PR looks reviewed with no verdict anywhere. The raise does not create this gap, but it does not fix it either, and it is the failure this workflow is meant to survive.

2. **The first review still caps at 20 turns, so the raise only half-solves large PRs.** `claude-review.yml:55` is unchanged at `--max-turns 20`. The gate refuses to start the second review unless the first review left bot output on the PR (`claude-second-review.yml:102-111`). A large PR whose first review hits 20 turns and posts nothing therefore gets no second review at all: the raise helps only PRs whose first review did post, which is the #135 case but not every large PR.

3. **No job timeout, so a hung 40-turn run can hold a runner and strand the marker.** With no `timeout-minutes` (`claude-second-review.yml:30-47`), the job runs to GitHub's six-hour default. If the job-level limit is what stops the run, the job is cancelled, and whether the release step (`claude-second-review.yml:180-202`) still gets to run then is not something the file states or tests; if it does not, the marker stays and check 1 (`claude-second-review.yml:69-73`) skips every later push, so the PR never gets another second review. If instead the action step itself fails or hits a step-level timeout, `if: always()` (`claude-second-review.yml:181`) runs the release step and the next push retries. The file's own comment at `claude-second-review.yml:178-179` describes this as the safe direction, a missed review rather than a repeated one, but the cost of a missed review is the whole point of the commit.

4. **The cost ceiling is turns alone.** There is no budget input, no per-PR size distinction and no timeout: every review gets the same 40 turns, so a small PR and a 2,000-line diff have the same worst-case spend. The allowed-tools list (`claude-second-review.yml:170`) caps what a turn can do, not how many turns are spent on it.

5. **A longer run holds the per-PR concurrency group longer.** Pushes that arrive during a run queue a pending gate that then finds the marker and skips (`claude-second-review.yml:37-42`). No correctness harm, but the window in which pushes are ignored grows with the run.

6. **No other logic reads the turn count.** The gate, the marker and the release step are unaffected by the number (`claude-second-review.yml:49-202`), so the only behaviour change is the ceiling itself. Nothing in the workflow breaks because of the raise.

## Test gaps

1. **Nothing pins the cap.** `scripts/check-workflows.sh:5-9` parses every workflow file and asserts selected lines (from line 10 on), but asserts nothing in `claude-second-review.yml`. A later edit could set the cap back to 20, or to 4, and CI would stay green. A one-line `grep -q 'max-turns 40'` assertion would pin it.

2. **Nothing asserts a timeout on either review job.** `scripts/check-workflows.sh:91-92, 112-113, 151-152, 180-181` checks `timeout-minutes` only for ci.yml jobs, and `scripts/check-workflows.sh:225` for ios-core. The two Claude review workflows are parsed but not checked, so risk 3 has no automated guard.

3. **The release-marker logic has no test.** It is shell inside YAML (`claude-second-review.yml:191-202`) and runs only on live PRs. The case in risk 1, inline comments but no verdict, is the one to pin; the counting is a few `jq` expressions that a small fixture could exercise.

4. **A run that finished is indistinguishable from a run that hit the cap.** The workflow records both as "posted something" (`claude-second-review.yml:197-202`), so no check can tell a complete second review from a truncated one. If that distinction matters, it needs a recorded signal, not just a count.

## Follow-ups

1. **Set a `timeout-minutes` on the "Review the fixes" step** (`claude-second-review.yml:132-134`), and a slightly larger one on the job, in line with the jobs in `ci.yml` (`ci.yml:50, 102, 114, 131, 149, 208`). A step value well above the expected 40-turn run, such as 45, bounds the wall clock without cutting a legitimate large review; because a step timeout fails the step rather than cancelling the job, `if: always()` then runs the release step and a hang ends with a released marker instead of a stranded one.

2. **Decide whether the first review's cap should move too** (`claude-review.yml:55`). Raising only the second cap leaves risk 2 in place; if the 20-turn cap is what a large PR cannot fit, both reviews need the same ceiling, or the workflow header should say why they differ.

3. **Make the release step require a verdict, not any bot review** (`claude-second-review.yml:191-196`), if a capped run without a verdict should count as not done. Otherwise say in the header that inline comments alone are accepted as a completed second review.

4. **Add the two assertions to `scripts/check-workflows.sh`**: the cap value and a `timeout-minutes` on the second-review step and job. Both are one grep each and they close test gaps 1 and 2.

5. **If cost matters, consider sizing the cap to the diff**, for example a lower ceiling on a small diff. Not needed now: a run that posts ends the retries, and the commit's reason for the raise is sound; the repeat cost falls only on runs that hit the cap with nothing posted.

## Verdict

sound with follow-ups.

The raise is a one-line ceiling change that touches no permission, no gate and no release logic, and the marker and the concurrency group bound it to one run at a time per PR, and to one run once a run posts; a run that hits the cap with nothing posted is retried on the next push at the full 40 turns. The follow-ups are the missing job timeout, the first review's unchanged 20-turn cap, and the release step counting inline comments as a completed review; none of them makes the change unsafe, and the first is the one to fix before a large PR hangs a runner.
