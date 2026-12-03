# Advisory review: PR #89, docs-only PRs skip the macOS test job (CHE-182)

Reviewed commit: `02e594de03abf0f59e82e39f9fa575a51302d196`, "ci: docs-only PRs skip the macOS test job; ios-core runs after merge and nightly (CHE-182) (#89)", 2026-11-30. Scope: advisory only. This ships nothing and does not stand in for pre-push-review. It is a static read of the commit and the current tree at `bfe564e`; no build or test was run for it. Where a citation gives a `ci.yml` line, it is the line in commit 02e594d. Later commits (CHE-226) split that single `test` job into `test-core`, `test-slow-banding`, `test-slow-mask` and an aggregate `test`; the same docs-only gate now sits on each macOS job.

## Summary

PR #89 adds a `changes` job to ci.yml that classifies a pull request's paths with `scripts/ci-changes.sh` and gates the macOS `test` job on its output (`ci.yml:21-39, 41-45` at 02e594d). It moves ios-core to its own workflow on push to main, a daily schedule and workflow_dispatch (`ios-core.yml:7-20`), adds `scripts/ci-changes.sh` and `scripts/test-ci-changes.sh`, moves the canImport(AppKit) guard into `scripts/check-no-canimport-appkit.sh` so it still runs on every PR in the `checks` job (`ci.yml:128-129`), and extends `scripts/check-workflows.sh` to assert the gate, the ios-core triggers and the classifier tests (`check-workflows.sh:53-107`).

The focus question is whether a PR that changes code can be classed docs-only and skip the macOS tests. For Swift code, it cannot. The classifier is fail-safe by construction: only `docs/*`, `site/*` and `*.md` are documentation, and everything else, including every path it does not recognise, is code (`ci-changes.sh:24-25`). Every file the macOS test jobs read is in a code-classified path: `Sources/*`, `Tests/*`, `Package.swift`, `Package.resolved`, `README.md`, `CHANGELOG.md`, `site/src/content/docs/*.md` (`ci-changes.sh:22-23`; the files the sweep reads are at `CookieChainDifferentialTests.swift:266-272`), plus `plugin/*` for the mask hook (`check-mask.sh:50`), `packaging/*` for the formula check (`check-formula.sh:3`) and `Makefile` (the default branch, `ci-changes.sh:25`). So a Swift change cannot hide behind the docs-only label.

The one literal exception is site source code. `site/astro.config.mjs`, `site/i18n.mjs`, `site/src/components/*.astro` and `site/package.json` are classed documentation (`ci-changes.sh:24`), so a PR that changes them skips every macOS test job. The macOS tests never read those files, so no Swift coverage is lost, but no PR-time job builds the site either (`pages.yml:6-7` triggers on push only). That gap predates this PR; it is listed as a follow-up, not a regression.

## Correctness risks

1. **Site source code is classed docs-only.** `ci-changes.sh:24` puts all of `site/**` in the documentation branch, except `site/src/content/docs/*.md` (`ci-changes.sh:23`). A PR that changes only `site/astro.config.mjs`, `site/i18n.mjs`, `site/src/components/*.astro` or `site/package.json` prints `code=false` and skips the macOS jobs (`ci.yml:45`; the same gate is at current `ci.yml:85` and `ci.yml:97`). The macOS tests do not read those files, so no Swift test is lost. The risk is the label: a real code change is called documentation, and the site has no PR-time build (`pages.yml:6-7` runs on push to main only), so a broken Astro build or a bad site dependency merges without any CI build. Severity: low, and it is the intended trade-off; the follow-up is a PR-time site build or a narrower `site/` exception.

2. **The docs exception list is hard-coded and must track every file swift test reads.** The list at `ci-changes.sh:22-23` covers today's readers: `README.md`, `CHANGELOG.md` and `site/src/content/docs/*.md` (`CookieChainDifferentialTests.swift:266-272`), plus `Sources/**/*.swift`. If a future test reads a file under `docs/` or `site/`, or a `.md` outside the code directories becomes a build input, the classifier will call that path documentation and skip the tests that read it. Nothing tests that the classifier's list and the sweep's list agree; the two are kept in step by hand. Severity: medium maintenance risk, not a bug today.

3. **`docs/credits.md` is docs-only and no workflow watches it.** The classifier puts it in the documentation branch (`ci-changes.sh:24`), and `pages.yml:6-7` lists `site/**`, `docs/site-colors.txt` and `docs/research/**` but not `docs/credits.md`. `scripts/check-site.sh:33-37` compares the body of `docs/credits.md` with `site/src/content/docs/credits.md` and fails on drift, but that check runs only in pages.yml. A PR that changes only `docs/credits.md` skips the macOS tests and does not trigger the site check, so the drift is not caught until a later site push. Pre-existing, but PR #89 makes `docs/` a no-test path. Severity: low.

4. **The classifier is the pull request's own copy.** For a same-repo pull request, the workflow and the scripts run from the merge commit, so a PR can weaken `scripts/ci-changes.sh` and skip tests it would otherwise run. `check-workflows.sh:59-61` asserts only that the `changes` job runs `scripts/ci-changes.sh` and has no `continue-on-error`; it does not assert the classifier's logic, and `test-ci-changes.sh:19-46` is also the PR's copy. The guard is the visible diff and review, not an independent check. Severity: low, inherent to `pull_request` workflows.

5. **The `changes` job has no time limit.** `ci.yml:21-39` gives it no `timeout-minutes`, so a hung checkout or diff can hold an Ubuntu runner for the 6-hour default, and because the macOS jobs need it (`ci.yml:42`), they wait behind it. `check-workflows.sh:59-61` does not require a timeout for `changes` (it requires one for `test` at `check-workflows.sh:86-87`). Severity: low availability risk; a 5-minute limit is enough.

6. **The gate depends on a merge commit and a shallow fetch.** The classify step computes `git diff --name-only --no-renames HEAD^1 HEAD` after `actions/checkout` with `fetch-depth: 2` (`ci.yml:26-36`), and falls back to `code=true` when `HEAD^2` is missing or the event is not a pull request (`ci.yml:35-39`). If the merge ref is unavailable, checkout fails or the fallback runs, and the tests run. The design is fail-open, which is correct; the risk is that the fail-open branch is untested (test gap 1). Severity: low.

7. **ios-core no longer runs on pull requests.** The workflow runs on push to main, a daily schedule and workflow_dispatch (`ios-core.yml:7-20`), and `check-workflows.sh:97-100` asserts it does not run on `pull_request`. A PR that changes `Sources/` in a way that breaks the iOS build (an API unavailable on iOS, a platform guard that compiles for macOS) merges green, because the macOS `test` job builds only for macOS. The break is caught after merge or by the next daily run. That is the stated trade-off (`ios-core.yml:4-6`), but it is a real test gap: no iOS gate exists before merge. Severity: medium, by design.

8. **The iOS push path filter duplicates the classifier's docs knowledge with no cross-check.** `ios-core.yml:12-15` excludes `site/**` and re-includes `site/src/content/docs/**.md`, because the sweep reads those pages (`CookieChainDifferentialTests.swift:266-269`). The classifier encodes the same fact at `ci-changes.sh:23`. `check-workflows.sh:97-106` asserts the triggers, schedule, dispatch, steps and timeout, but not the paths filter, so one list can drift from the other without a failing check. Severity: medium maintenance risk.

9. **A failed scheduled ios-core run notifies whoever last edited the cron line.** The workflow comment says so (`ios-core.yml:5-6`). The daily run is a canary, but its failure notification is not tied to the author of the breaking commit. Severity: low; a follow-up is an explicit notification or a named owner.

10. **The direct invocation of the new canImport guard is untested.** `scripts/check-no-canimport-appkit.sh:9` changes directory relative to `$0`; the `checks` job runs it directly (`ci.yml:128-129` at 02e594d; current `ci.yml:221-222`), while the only test exercises it through `check-ios-core.sh:20-21` (`test-check-ios-core.sh:131-138`). A path bug in the direct invocation would not be caught. Severity: low.

## Test gaps

1. **The fail-open branch of the classify step is untested.** `ci.yml:35-39` has an `else` that writes `code=true` when `HEAD^2` is missing or the event is not a pull request, and the workflow relies on `changes` failing to run the tests. `test-ci-changes.sh:45-46` tests the classifier's empty input, but nothing runs the workflow's `else` or checks that a failed `changes` leads to `test` running. `check-workflows.sh:59-61` only asserts the run step mentions `scripts/ci-changes.sh`. Cite `ci.yml:35-39`, `check-workflows.sh:59-61`.

2. **No test covers a rename end to end.** The commit says a rename lists both sides (`ci.yml:36` uses `--no-renames`), but `test-ci-changes.sh:19-46` has no rename case; it tests the classifier's line input only. A future change to the diff command could drop one side without a failing test. Cite `ci.yml:36`, `test-ci-changes.sh:19-46`.

3. **No test covers a path with a space or a quoted path.** `git diff --name-only` quotes unusual paths; the classifier's default branch fails open (`ci-changes.sh:25`), which is safe, but no test pins it. Cite `test-ci-changes.sh:19-46`, `ci-changes.sh:25`.

4. **No test pins the ios-core paths filter.** `check-workflows.sh:97-106` asserts push to main, a schedule, workflow_dispatch, the two scripts and a timeout, but not `paths` (`ios-core.yml:12-15`). A change that drops the `site/src/content/docs/**.md` re-include would skip iOS on a merge that changes a page the sweep reads. Cite `ios-core.yml:12-15`, `check-workflows.sh:97-106`.

5. **No test pins that `checks` stays ungated.** `check-workflows.sh:64-66` asserts the canImport step is in `checks`, but nothing asserts that `checks` has no `needs` or `if:` (`ci.yml:120-133` at 02e594d; current `ci.yml:213-226`). If someone gated `checks` on the docs-only output, a docs-only PR would skip `check-workflows.sh` and `check-readme.sh`. Cite `ci.yml:120-133`, `check-workflows.sh:64-66`.

6. **No test pins that pages.yml watches every docs file check-site.sh reads.** `pages.yml:6-7` lists `docs/site-colors.txt` and `docs/research/**` but not `docs/credits.md`, while `check-site.sh:33-37` reads it. Cite `pages.yml:6-7`, `check-site.sh:33-37`.

7. **The direct invocation of `check-no-canimport-appkit.sh` has no test.** The self-test covers it only through `check-ios-core.sh:20-21` (`test-check-ios-core.sh:131-138`), not the `checks` job's direct call (`ci.yml:128-129`). Cite `ci.yml:128-129`, `test-check-ios-core.sh:131-138`.

8. **At the commit there was no test for the skipped `test` check.** PR #89 relied on GitHub reporting a job skipped by an `if` as Success (`ci.yml:43-45`). The current tree replaced that single job with an aggregate `test` job that runs on `always()` and fails on a skip that is not a docs-only PR (`ci.yml:112-122`), decided by `ci-test-gate.sh:8-23` and covered by `test-ci-test-gate.sh:17-38`, including a docs-only PR with a failed job at `test-ci-test-gate.sh:30`. Cite `ci.yml:43-45`, `ci-test-gate.sh:8-23`.

## Follow-ups

1. Keep the classifier's docs exception list (`ci-changes.sh:22-24`) and the sweep's file list (`CookieChainDifferentialTests.swift:266-272`) in one place, or add a test that fails when a file the sweep reads is classified as documentation.
2. Add a PR-time site build, or narrow the `site/` exception, so site code changes are not both labelled docs-only and left unbuilt until push (`pages.yml:6-7`).
3. Add `docs/credits.md` to pages.yml's paths, or move the credits comparison to a check that runs on every push (`pages.yml:6-7`, `check-site.sh:33-37`).
4. Add `timeout-minutes: 5` to the `changes` job and have `check-workflows.sh` require it (`ci.yml:21-39`, `check-workflows.sh:59-61`).
5. Assert the ios-core paths filter in `check-workflows.sh` (`ios-core.yml:12-15`, `check-workflows.sh:97-106`).
6. Test the workflow's fail-open branch and a rename end to end (`ci.yml:35-39`, `test-ci-changes.sh:19-46`).
7. Decide the iOS PR gate: a build-only iOS job on `Sources/` changes, or accept post-merge detection and make the daily failure notification reach a named owner (`ios-core.yml:4-6`, `ios-core.yml:22-24`).
8. Add a direct-invocation test for `check-no-canimport-appkit.sh` (`ci.yml:128-129`, `test-check-ios-core.sh:131-138`).

## Verdict

sound with follow-ups.

The docs-only classification cannot hide a Swift code change from the macOS tests: every input those jobs read is code-classified, and unknown paths fail open (`ci-changes.sh:22-25, 29`). The literal exception is site source code, which the macOS tests do not cover and which no PR-time job builds (`pages.yml:6-7`). The follow-ups are maintenance of the two path lists, a PR-time site build, the `docs/credits.md` drift, a timeout on the `changes` job, the missing iOS PR gate (a stated trade-off), and tests for the workflow-level fail-open and rename paths. None of them lets a Swift change skip the tests today.
