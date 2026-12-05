# Advisory review: PR #162, only the newest pending iOS core run on main

Reviewed commit: `e59e3e2c8c75f339b93c539d3dea7ccc3382f1b0`, "ci: keep only the newest pending iOS core run on main (#162)", 2026-12-03.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It is a static read of the commit and the tree at `ee45fc9c` (origin/main has since moved to cb45f325; current-tree line numbers here are at ee45fc9c, and `ios-core.yml` is identical at both); no build or test was run for it. `.github/workflows/ios-core.yml` lines 1-34 are unchanged between `e59e3e2c` and `ee45fc9c`, so its citations hold at both; lines 35+ were rewritten by PR #113 (`566127e3`, 2026-12-04), whose citations are `ee45fc9c` numbers. The PR's motivating facts (one run per merge, up to 35 minutes) are true at the commit and were superseded by the split.

## Summary

The commit adds one block to `.github/workflows/ios-core.yml`:

```
concurrency:
  group: ios-core-${{ github.event_name == 'push' && github.ref || github.run_id }}
  cancel-in-progress: false
```

(`.github/workflows/ios-core.yml:28-30`). The stated reason (commit message): push runs to main share one concurrency group (cancel-in-progress false), so a running iOS job finishes and only the newest pending run is kept; schedule and workflow_dispatch runs get their own group and are never dropped. Each run then held a macOS runner for up to 35 minutes and gated nothing; a burst of merges queued one run per merge, ahead of pull request CI. Trade-off (commit message, and the file comment at `.github/workflows/ios-core.yml:22-27`): a dropped middle merge has no iOS result of its own.

The expression parses as `(event_name == 'push' && github.ref) || github.run_id`, so the group is `ios-core-refs/heads/main` for pushes and `ios-core-<run_id>` for schedule and workflow_dispatch. The trigger is limited to `branches: [main]` (`.github/workflows/ios-core.yml:8-9`), so in practice push runs all share one group; "one group per branch" (`.github/workflows/ios-core.yml:22`) is forward-looking wording, not a second group that exists today. Push runs: a running job is never cancelled (`cancel-in-progress: false`), and GitHub keeps only the newest pending run per group, so older pending runs are cancelled while pending and show grey. Schedule and manual runs get a fresh group per run id, so they never wait for or drop their neighbours.

The focus question is whether this setting can cancel or starve a run that should complete. The answer is: a running run can never be cancelled; a scheduled or manual run can never be dropped, but it can still lose its slot only by runner availability, not by this setting; a middle push run in a burst can be dropped (by design, acknowledged in the commit). Nothing in the block cancels a scheduled run, a manual run, or a running push run.

## Correctness risks

1. **A break fixed inside a burst can be invisible.** The header comment says an iOS break "shows red on the next run's commit, which may be a later merge" (`.github/workflows/ios-core.yml:26-27`). That covers the case where a break stands into the next merge, but it understates the worst case: if the broken commit is followed by a fix commit in the same burst, the newest pending run keeps only the fix commit's run, that run is green, and the broken commit never gets red or green. The trade-off comment (`.github/workflows/ios-core.yml:26-27`) does not name this case; it reads as if the break always surfaces on a later commit.
2. **The header comment is stale after the split.** The commit comment says "each 35-minute run" (`.github/workflows/ios-core.yml:23`); PR #113 (`566127e3`, 2026-12-04) split the run, raised the job timeout to 50 (`.github/workflows/ios-core.yml:48-51`) and left the 35-minute wording in place (`.github/workflows/ios-core.yml:23`). Also, "per branch" (`.github/workflows/ios-core.yml:22`) describes a shape that only ever exists as one group today, since the push trigger is main-only. The setting itself is unchanged by the split, so this is documentation drift, not a behaviour bug.
3. **The runner-contention benefit is partial.** The motivation is a burst of merges queuing one macOS run per merge (`.github/workflows/ios-core.yml:23-24`). The shared group fixes push runs only. Schedule (`cron: '17 10 * * *'`, `.github/workflows/ios-core.yml:19`) and workflow_dispatch runs keep unique groups (`.github/workflows/ios-core.yml:22-24`), so the daily run still holds a macOS runner in parallel with push runs and is still in the same queue as pull request CI. That is the stated intent ("never dropped"), not a bug, but the header comment implies the burst problem is gone, and the daily run's runner contention is unchanged.
4. **The concurrency block is unpinned and unverified.** Nothing in `scripts/check-workflows.sh` asserts the group expression or `cancel-in-progress: false` (`scripts/check-workflows.sh:211-264` checks triggers, timeouts, skip lists and suites, never the concurrency block). A later edit that flips `cancel-in-progress` to true, or inverts the condition, would cancel running iOS jobs with every gate green. The YAML parses and the workflow still runs, so nothing local would catch it.
5. **The platform-side trade-off is not pinned.** The "only the newest pending run is kept" behaviour (`.github/workflows/ios-core.yml:25`) is GitHub's queue rule, cited the same way by `.github/workflows/claude-second-review.yml:37-39`; no local test can assert it, and no comment in the file pins down what happens to a middle merge's commit (grey, no result). Risk 1's failure mode would survive any future platform change in either direction.
6. **One expression detail to keep honest in review.** The `&&`/`||` split means a push whose `github.ref` were ever falsy would fall through to the run-id group (false || run_id), which would make a push run use a unique group and wait for nothing. Not reachable today (`refs/heads/main` is always truthy), but it is the one place the group name is not simply "push runs share one group"; a reader who later changes `github.ref` to something else could silently move push runs to unique groups (`.github/workflows/ios-core.yml:29`).

## Test gaps

1. **Nothing pins the concurrency block.** `scripts/check-workflows.sh:211-264` parses `ios-core.yml` and asserts the trigger, timeouts, skip list and suites, but never asserts `concurrency.group` or `cancel-in-progress: false`. A one-line grep or a YAML assertion would close it.
2. **Nothing tests the group expression semantics.** The conditional group is evaluated only by GitHub at runtime. A typo in the `&&`/`||` logic, or a wrong context (`github.ref` vs `github.event.ref`), compiles as valid YAML and fails silently or quietly degrades the setting, with no local check able to catch it (`.github/workflows/ios-core.yml:29`).
3. **Nothing asserts the dropped-middle-merge semantics.** The core trade-off (middle merge shows grey, no result of its own) is only a comment and the commit message; no fixture or dry-run exercises it. A documented expectation in the header comment would at least survive future edits (`.github/workflows/ios-core.yml:26-27`).

## Follow-ups

1. **Pin the concurrency block in `scripts/check-workflows.sh`.** Assert that `ios-core.yml` has `concurrency.group` equal to the push-ref/run-id expression and `cancel-in-progress: false`; one grep, keeps risk 4 closed.
2. **Fix the stale header comment.** `.github/workflows/ios-core.yml:23` ("each 35-minute run") should say the current timeout (50 after the split, `.github/workflows/ios-core.yml:48-51`) and, per risk 2, drop or qualify the "per branch" wording at `.github/workflows/ios-core.yml:22`.
3. **Name the invisible-break case in the header comment** (`.github/workflows/ios-core.yml:26-27`): a break fixed in a later merge of the same burst never gets a result at all, not just "shows red on a later commit". One sentence closes risk 1's documentation gap.
4. **Decide whether the daily run needs the same queue protection.** Not urgent. Scheduled and dispatch runs are intentionally never dropped, and they can still hold a macOS runner in parallel with pushes (risk 3); if runner contention is the real worry, a per-workflow-class group that keeps the daily run pending ahead of push runs, or a shared drop-only-if-already-queued group, would be the change to evaluate. Worth a sentence in the header if it is not done.
5. **Keep the "only the newest pending run" line honest in the header** (`.github/workflows/ios-core.yml:25`): it is a platform rule, not a property this file guarantees, and the comment should not read as if it is enforced here.

## Verdict

sound with follow-ups

The block is correct as written: it never cancels a running job, never drops a scheduled or manual run, and keeps only the newest pending push run, which is exactly the stated trade-off. The risk it carries is documentation and verification drift: a stale 35-minute comment, a "per branch" wording that has no per-branch group, an invisible-break case the header does not name, and an unpinned concurrency block that nothing in `scripts/check-workflows.sh` checks. None of these makes the setting unsafe; the first follow-up (the check-workflows assertion) is the one to do before the next edit to the file.
