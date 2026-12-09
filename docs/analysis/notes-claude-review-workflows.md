# The two Claude PR review workflows

Read-only analysis of `.github/workflows/claude-review.yml` and `.github/workflows/claude-second-review.yml`, written for CHE-758 at origin/main `df614ee7`; line cites are anchored at this branch's base `2fa5326`, where no cited file differs. No source file changed. The trigger and permission rows live in `docs/analysis/workflows-inventory.md:37-38` and `docs/analysis/ci-inventory.md:31-32`; this note covers what each workflow asks for, its turn limit, when it runs, and when it does not. Every claim cites a file and line in the tree. "Pinned by" names the local check that fixes the behaviour, or `no test`.

The only local check on these two files is the YAML parse in `scripts/check-workflows.sh:5-9`, which loads every `.github/workflows/*.yml` and fails on a parse error. No assert in that script names either file, so nothing in CI fixes a trigger list, a model, a turn cap or a permission (`scripts/check-workflows.sh:10-445`, which covers `ci.yml`, `release.yml`, `pages.yml`, `npm-publish.yml` and `ios-core.yml` only). `scripts/check-windows-pins.sh` takes `ci.yml` as its default target (`:8`) and reads only the `windows-core` job of whatever file it is given (`:14`), so the floating action tags in the review files are unchecked too. That is why almost every row below reads `no test`.

## Summary

Both jobs live outside `ci.yml`, so neither is in the `test` aggregate's `needs:` (`scripts/check-workflows.sh:238-268` checks only that job's shape). Whether either is a required check is branch-protection state, not repo state (as `docs/analysis/notes-windows-ci.md` says for the Windows jobs). Each posts comments through `anthropics/claude-code-action@v1` on `claude-opus-5-5`, with the same 40-turn ceiling and the same four allowed tools.

| Behaviour | Where | Pinned by |
|---|---|---|
| First review runs on `opened`, `ready_for_review`, `reopened` | `.github/workflows/claude-review.yml:3-5` | no test |
| `synchronize` (a push to an open PR) is not a trigger of the first review | `.github/workflows/claude-review.yml:5` | no test |
| Draft PRs and fork PRs are skipped by both jobs | `.github/workflows/claude-review.yml:11-13`, `.github/workflows/claude-second-review.yml:32-34` | no test |
| Second review runs on `synchronize` only | `.github/workflows/claude-second-review.yml:26-28` | no test |
| At most one second review per PR, keyed on a marker comment | `.github/workflows/claude-second-review.yml:69-73`, `:115-118` | no test |
| 40 turns, `claude-opus-5-5`, four allowed tools, both jobs | `.github/workflows/claude-review.yml:53-56`, `.github/workflows/claude-second-review.yml:167-170` | no test |
| No `timeout-minutes` on either job, so GitHub's 6-hour default applies | `.github/workflows/claude-review.yml:8-14`, `.github/workflows/claude-second-review.yml:31-35` | no test; `docs/analysis/ci-inventory.md:87` records it |
| `fetch-depth: 1`, so the model sees one commit and reads the diff through `gh pr diff` | `.github/workflows/claude-review.yml:20-23`, `.github/workflows/claude-second-review.yml:123-127`, tool lists `:56` and `:170` | no test |

The asymmetry that answers the card: the first review listens to three lifecycle events and not to pushes, so a fix pushed to an open PR is not re-reviewed by `claude-review.yml`. `claude-second-review.yml` exists to cover exactly one of those pushes, and only once per PR. The header states both reasons (`:7-9` for the gap, `:12-15` for the one-run gate).

## First review

### When it runs

- Three event types: `opened`, `ready_for_review`, `reopened` (`.github/workflows/claude-review.yml:3-5`). `synchronize` is absent from that list, which is the whole reason the second workflow exists (`.github/workflows/claude-second-review.yml:7-9`).
- The job-level `if:` requires a non-draft PR whose head repo equals the base repo (`.github/workflows/claude-review.yml:11-13`). The comment gives the reason: forks get no secrets, so `CLAUDE_CODE_OAUTH_TOKEN` would be empty and the run could only fail (`.github/workflows/claude-review.yml:9-10`).
- Consequence for a draft: nothing runs at `opened` because `draft == false` fails (`.github/workflows/claude-review.yml:12`); marking it ready fires `ready_for_review` and the review runs then (`.github/workflows/claude-review.yml:5`).
- Consequence for a reopen: each `reopened` starts a fresh first review, and each is a new run of the same workflow, so a PR closed and reopened twice gets two first reviews (`.github/workflows/claude-review.yml:5`). The second review's marker is not reset by a reopen, so the one-second-review budget is per PR, not per first review (`.github/workflows/claude-second-review.yml:69-73`).

### What it asks for

- Model and budget: `--model claude-opus-5-5`, `--max-turns 40`, and four allowed tools, the inline-comment MCP tool plus `gh pr comment`, `gh pr diff` and `gh pr view` (`.github/workflows/claude-review.yml:53-56`). No other `gh` verb is permitted, so the run cannot push or edit a label (`.github/workflows/claude-review.yml:56`).
- The prompt names the repo shape (`.github/workflows/claude-review.yml:34-36`), then the security-sensitive paths: `Sources/CheapshotPortable/Redaction/`, the golden cases under `Tests/CheapshotPortableTests/Golden/`, `plugin/hooks/`, `plugin/scripts/` and `mcp/` (`.github/workflows/claude-review.yml:38-41`).
- What it wants flagged: a weakened or reordered rule, a regex that no longer matches its golden case, a raw or bypass path that skips redaction, logging of raw OCR text, and a shell hook that breaks under plain sh or mishandles quoting (`.github/workflows/claude-review.yml:41-45`). It restates the POSIX sh limit (`.github/workflows/claude-review.yml:46`).
- Output shape: weakest point first, correctness and security only, style only when it hides a bug, inline comments per line plus one top-level verdict, plain prose with no em dashes (`.github/workflows/claude-review.yml:48-52`).
- `track_progress: true` is set here (`.github/workflows/claude-review.yml:29`), so the action posts progress notes while it works; the second review turns it off on purpose (`.github/workflows/claude-second-review.yml:129-131`).

### Permissions and limits

- `contents: read`, `pull-requests: write`, `id-token: write` at job level, and no workflow-level block (`.github/workflows/claude-review.yml:15-18`). There is no `contents: write`, which matches the tool list: comments only (`.github/workflows/claude-review.yml:56`).
- One step pair: checkout at `fetch-depth: 1` (`.github/workflows/claude-review.yml:20-23`), then the action with `secrets.CLAUDE_CODE_OAUTH_TOKEN` (`.github/workflows/claude-review.yml:26-28`).
- Both action refs are floating tags: `actions/checkout@v6` (`.github/workflows/claude-review.yml:21`) and `anthropics/claude-code-action@v1` (`.github/workflows/claude-review.yml:26`), which `docs/analysis/workflows-inventory.md:77-84` lists as an inconsistency.

## Second review

### Gate, in order

The first step decides everything and is plain `shell: bash` (`.github/workflows/claude-second-review.yml:49-53`), with `GH_TOKEN` from `github.token` and the PR's number, head sha and head ref in env (`:54-59`). It pulls all issue comments once into a file, `--paginate --slurp` collapsed with `jq 'add // []'` (`:63-64`), because passing JSON through `echo` can corrupt escapes (`:61-62`).

1. Marker check: a `github-actions[bot]` comment containing `<!-- claude-second-review -->` means the second review already ran, so `run=false` and the step exits 0 (`:69-73`). Only that marker counts, so quoting the text in a hand-written comment cannot switch the review off (`:66-68`).
2. Finished first review: it lists this PR's commit shas (`:83`), then counts runs of `claude-review.yml` on the head branch with `status=completed`, keeping only conclusions `success` or `failure` and only runs whose `pull_requests` mention this PR number or whose `head_sha` is one of this PR's commits (`:84-90`). A zero count is a skip (`:91-95`), which is why a push made before or during the first review does not spend the one second review (`:75-77`). A failed run counts, because the bot can error after posting; a skipped draft run does not (`:80-82`, `:88`).
3. Output actually on the PR: a finished run is not enough, so it counts bot top-level comments that are not the action's own progress or error note (`:102-104`) plus bot reviews (`:105-106`), and skips when the sum is 0 (`:107-111`). The bot test is `user.type == "Bot"` and a login starting `claude` (`:102`).
4. Due: the marker goes up first, with the first nine characters of the head sha (`:113-120`), and `run=true` (`:121`), so a push arriving mid-review is stopped by check 1 (`:113-114`).

The remaining steps are all conditional on that output: checkout (`:123-127`), the review (`:132-133`), and the release step which also requires `always()` (`:180-181`).

### What it asks for

- Same repo description, same security-sensitive paths, same flag list: `:141-153` is the text of `.github/workflows/claude-review.yml:34-46` word for word.
- Its own job: read the first review's comments and the current diff, and for each earlier comment say resolved, partly resolved or still open, then report only what the new commits introduced, without repeating resolved points (`:155-166`).
- Same output contract (weakest point first, inline comments plus one top-level verdict, no em dashes), and one addition: the verdict must be headed "Second review" (`:164-166`), which the first review does not ask for (`.github/workflows/claude-review.yml:48-52`). The release step keys on that heading (`:194`).
- Same knobs: `claude-opus-5-5`, `--max-turns 40`, four allowed tools (`:167-170`). `track_progress` is not set at all (`:134-136`), so the release step sees only real review output (`:129-131`).

### Loop safety and the release step

- One gate at a time per PR: `concurrency.group` is `claude-second-review-<pr number>` with `cancel-in-progress: false` (`:40-42`). The comment explains the queue rule: GitHub keeps one pending run per group, a newer pending run cancels an older one, and the run that waited finds the marker and skips (`:36-39`). A review in progress is never cancelled (`:36-37`).
- `permissions:` adds `actions: read` over the first workflow's three, because the gate reads `claude-review.yml`'s run list (`:43-47`, used at `:84`).
- The last step asks whether the review left anything: bot comments since the marker headed `Second review` after stripping leading whitespace and `#`/`*`/`_` (`:191-194`), plus bot reviews with `submitted_at` after the marker's `created_at` (`:195-196`). It prints both counts (`:197`).
- On a zero sum it PATCHes the marker into a note without the marker, saying the next push will start it again (`:198-202`). That covers a failed run and a run the action skipped while reporting success (`:17-21`). A failed `gh` call leaves the marker in place, so the result is a missed review, never a repeated one (`:177-179`).
- Nothing else in the tree reads these outputs: the gate's `run` is consumed only inside this file (`:124`, `:133`, `:181`).

## Open questions

1. **The first review's cap is 40, and the note in the older review says 20.** Both files now carry `--max-turns 40` (`.github/workflows/claude-review.yml:55`, `.github/workflows/claude-second-review.yml:169`), while `docs/analysis/review-PR-139.md:22` records the first at 20. `docs/analysis/review-PR-139.md:34` also says nothing asserts the number, and that still holds (`scripts/check-workflows.sh:10-445`). Should the two caps be pinned by a `grep -q` pair, now that they match?
2. **The marker's identity depends on one login string.** Check 1 matches `github-actions[bot]` exactly (`.github/workflows/claude-second-review.yml:69`), the login of the `github.token` that posts the marker (`:55`, `:115`), while check 3 and the release step match any bot whose login starts with `claude` (`:102`, `:191`). The two tests are different on purpose: the marker is posted by the workflow token, the review by the Claude app. Switching check 1 to `startswith("claude")` would stop it seeing the marker at all. If the marker were ever posted under another token, check 1 would stop firing and every qualifying push would start another second review, each with its own 40-turn cap. Is a comment next to `:69` saying why the login is fixed worth adding?
3. **The release step accepts any bot review, not a verdict.** Reviews are counted by `submitted_at` alone (`.github/workflows/claude-second-review.yml:195-196`), so a capped run that posted inline comments and no top-level "Second review" verdict counts as done and keeps its marker (`:198`). `docs/analysis/review-PR-139.md:48` raises the same point. Should the verdict heading be required, or is "the bot wrote something" the intended contract?
4. **Check 3 depends on two English strings.** The progress and error notes are excluded by `test("Claude Code is working|Claude encountered an error")` (`.github/workflows/claude-second-review.yml:104`). Those are the action's own wording, not this repo's. If `claude-code-action` rephrases them, a progress note counts as review output and the gate can start a second review after a first review that posted nothing. Is a version-pinned ref, or an assertion on both strings, worth adding?
5. **Who uses `id-token: write` is not visible in this tree.** Both jobs request it (`.github/workflows/claude-review.yml:18`, `.github/workflows/claude-second-review.yml:46`). No step in either file names an environment, and the model authenticates with `secrets.CLAUDE_CODE_OAUTH_TOKEN` (`:28`, `:136`), but `anthropics/claude-code-action@v1` itself is the likely consumer: neither step passes a `github_token` input, and the action is expected to mint its GitHub token through an OIDC exchange in that case. That is outside the repo, so check the action's own documentation before dropping the permission; dropping it on a guess could stop both reviews posting. npm-publish needs its `id-token` for trusted publishing (`docs/analysis/workflows-inventory.md:40`).
6. **Neither job sets `timeout-minutes`.** The defaults are the 6-hour GitHub limit, noted for these jobs in `docs/analysis/ci-inventory.md:87`. `--max-turns 40` bounds turns, not wall clock (`:55`, `:169`), so a hung API call holds a runner. Worth a number, in line with the bounded jobs in `ci.yml`?
7. **The two workflows do not gate each other.** The first review has no concurrency group (`.github/workflows/claude-review.yml:8-14`), so two `reopened` events can run two first reviews at once, and the second review's check 2 counts finished runs rather than the newest one (`:84-95`). That has one visible harm: if a reopened first review is still running when a push starts the second review (check 2 passes on the earlier finished run), the first review's late submission lands after the marker, and the release step counts any bot review by `submitted_at` (`.github/workflows/claude-second-review.yml:195-196`, the same gap as question 3). A second review that then posts nothing keeps its marker, so the PR never gets one. Should the release step key on the "Second review" heading for reviews too, or should the first review get a concurrency group?

TLDR: `claude-review.yml` fires on open, ready and reopen only, so a push to an open PR gets no first review; `claude-second-review.yml` fires on the first push after a first review that finished and left output, once per PR, behind a marker that is released only when the review posted nothing.
