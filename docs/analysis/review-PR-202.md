# Review: PR #202, first Claude review --max-turns from 20 to 40

Advisory review of merged squash commit `b86e4e0d` (PR #202, "ci: raise first Claude review --max-turns from 20 to 40"). Nothing ships from this document. It reads the commit (`git diff b86e4e0d~1 b86e4e0d`) and the current tree. The commit changes one line in `.github/workflows/claude-review.yml`. Tree: reviewed commit `b86e4e0d` plus current tree origin/main `6f0ac742`. Line numbers in `claude-review.yml` and `claude-second-review.yml` are the same at `b86e4e0d` and in the current tree, since neither file changed after this commit (`git log b86e4e0d..6f0ac742` on both files is empty); `scripts/check-workflows.sh` line numbers are from the current tree.

## Summary

The commit raises one value in the first-review workflow: `claude-review.yml:55` goes from `--max-turns 20` at `b86e4e0d~1` to `--max-turns 40` at `b86e4e0d`. That line sits in the `claude_args` block (`claude-review.yml:53-56`) of the only `anthropics/claude-code-action@v1` step in the file, `Review pull request` (`claude-review.yml:25-26`). So the cap is applied to the same step the first review uses, and no other step in that workflow runs Claude.

On the second focus question: the second-review workflow already carries `--max-turns 40` at `claude-second-review.yml:169`, unchanged by this commit. Its own history shows it was raised from 20 to 40 in `a03bef65` (#139). After this commit the two workflows use the same cap, 40, on the same shape of step (the second review's step is `Review the fixes`, `claude-second-review.yml:132-134`). So the second-review workflow still matches it.

The commit message says the #196 run ended "after 21" turns. The cap it replaced was 20 (`claude-review.yml:55` at `b86e4e0d~1`), so "after 21" is loose phrasing, not a behavior difference; it does not affect the change.

## Correctness risks

**R1. A fixed 40-turn ceiling still permits a run that posts no verdict.** The prompt asks the model to "Use inline comments for specific lines and one top-level comment for the overall verdict" (`claude-review.yml:48-52`), and the cap is 40 (`claude-review.yml:55`). Nothing in the prompt reserves turns for the verdict or posts it before the inline comments. Failure scenario: a large redaction PR with many inline findings spends all 40 turns on inline comments and reaches the cap before the top-level verdict, which is the exact failure the commit message describes for #196 at 20 turns. The change lowers the chance; it does not guarantee a verdict. This is the central risk, and it is reduced, not introduced.

**R2. A first review that posts nothing has no retry.** The first review runs on `opened`, `ready_for_review` and `reopened` only (`claude-review.yml:3-5`). Unlike the second review, which posts a marker and has a release step that lets the next push try again (`claude-second-review.yml:172-202`), the first review has no marker and no retry. Failure scenario: the first review exhausts turns and posts nothing, and nothing runs again until the PR is reopened or marked ready again. It can also block the second review: its gate skips when the first review finished but left nothing on the PR (`claude-second-review.yml:97-111`), so later pushes get no Claude review either. Whether a max-turns stop counts as "nothing" depends on the final text of the first review's progress comment (`track_progress: true`, `claude-review.yml:29`), since the gate ignores only bodies matching "Claude Code is working" or "Claude encountered an error" (`claude-second-review.yml:104`); that wording was not checked here. The cap raise reduces how often this happens, but the gap stands. Pre-existing, not introduced by this commit.

**R3. The worst-case turn count doubles, and token cost can more than double.** The first review runs `claude-opus-5-5` (`claude-review.yml:54`) with no `timeout-minutes` on the job or step (`claude-review.yml:8-56`; GitHub's default job limit of 360 minutes applies), so the 40-turn ceiling raises the worst-case turn count on a large PR from 20 to 40. Failure scenario: a very large PR can now spend up to twice the turns on the first review before it posts anything; token cost can grow faster than the turn count, since each turn resends the conversation so far. This is a resource note, not a correctness defect.

**R4. The two caps are independent literals with no drift check.** `claude-review.yml:55` and `claude-second-review.yml:169` both say 40 today, but nothing asserts that they match. `scripts/check-workflows.sh` parses every workflow (`scripts/check-workflows.sh:5-9`) and checks many specific lines, but it never reads `--max-turns` from either file. Failure scenario: a later edit changes one cap and not the other, and the two reviews drift apart silently while CI stays green. This is the gap behind T1.

## Test gaps

**T1. No check pins the two caps to the same value.** `scripts/check-workflows.sh:5-9` parses the workflows, and lines 10 through 418 assert many specific lines, but none reads `--max-turns` from `claude-review.yml` or `claude-second-review.yml`. A future edit to one value passes CI. This is the gap behind R4.

**T2. No check pins the cap to the review step.** The only `claude-code-action@v1` step in `claude-review.yml` is the review step (`claude-review.yml:25-26`), so the cap at line 55 is on it by inspection, but nothing asserts that. Failure scenario: a future second Claude step is added and the cap is left on the wrong one, and the review runs at the action's default turn limit instead of 40. Low likelihood.

**T3. The "posts a verdict" outcome has no test.** The requirement is stated only in prose (`claude-review.yml:48-52`). There is no local test for it; the only evidence is a CI run, and the commit cites one run (#196) without a committed log. Failure scenario: the cap is raised again without evidence that 40 was enough, and a run still ends with no verdict. This is the gap behind R1.

**T4. The YAML parse check does not validate `claude_args`.** `scripts/check-workflows.sh:8` parses each workflow, but `--max-turns 40` lives inside a block scalar (`claude-review.yml:53-56`), so a typo in the flag name or value parses fine and fails only at run time. This is a gap in the existing check, not new.

## Follow-ups

1. Add a check to `scripts/check-workflows.sh` that reads the `claude_args` block scalar from both `claude-review.yml` and `claude-second-review.yml` and asserts the same `--max-turns` value, or hoist the value to one place (T1, R4).
2. Have the first review post the top-level verdict before its inline comments, or reserve turns for the verdict, so a run at the cap cannot end with no verdict (R1, T3).
3. Add a first-review release or retry path, mirroring the second review's marker, so a first review that posts nothing is retried on the next push rather than only on reopen or ready_for_review (R2). That also needs `synchronize` in `claude-review.yml:3-5`, gated by the marker so a finished first review does not rerun on every push. The second review then has to tell a real first-review run apart from a gated no-op: its step 2 counts any completed `claude-review.yml` run that ended `success` or `failure` as a finished first review (`claude-second-review.yml:84-90`), and a run the gate turns into a no-op still ends `success`, so step 2 should check the gate step output or a skipped job.
4. Record the actual turn count the #196 run needed, so the next cap change is based on a measured number rather than one run's anecdote (R1).
5. Consider a `timeout-minutes` on the first-review job, since doubling the cap doubles the worst-case turn count (R3).
6. No action on the commit message's "after 21": it is a merged commit on main, which is not rewritten. Noted only so a reader does not take it as a behavior difference.

## Verdict

**sound with follow-ups**

The change does what it claims: the cap on the first review's only review step is raised from 20 to 40 (`claude-review.yml:55`), and the second-review workflow already carries 40 (`claude-second-review.yml:169`), so they match. The open items are a fixed ceiling that still allows a no-verdict run (R1), no retry for a first review that posts nothing (R2), a doubled worst-case turn count (R3), and no automated check that the two caps stay matched (R4, T1). None of them is a regression, and none weakens redaction.
