# Notes: ci-changes and ci-test-gate path rules (advisory)

Read-only note for CHE-665, checked against the current tree origin/main `e5a2ec19`. It reads
`scripts/ci-changes.sh`, `scripts/ci-test-gate.sh`, their callers in `.github/workflows/ci.yml` and
`scripts/check-workflows.sh`, and their tests. This note adds no source or test change. Every claim
below cites the line it rests on. Nothing here is a defect report; the follow-ups at the end are
observations for a later card.

## Purpose

- `scripts/ci-changes.sh` classifies changed paths for a pull request. It reads paths on stdin, one
  per line, and prints one line for `$GITHUB_OUTPUT`: `code=false` when every path is documentation,
  `code=true` otherwise, including when it receives no paths at all (fail open)
  (`scripts/ci-changes.sh:2-6`, `scripts/ci-changes.sh:15`, `scripts/ci-changes.sh:29-30`).
- The output feeds the `if:` on the macOS test jobs, so `code=false` lets them skip and free their
  Mac runners (`ci.yml:18-20`, `ci.yml:44-45`, `ci.yml:106`, `ci.yml:118`, `ci.yml:132`,
  `ci.yml:150`).
- `scripts/ci-test-gate.sh` is the aggregate `test` job's verdict. It reads `NEEDS`, the job's
  `toJSON(needs)`, and passes only when every macOS test job it needs succeeded, or skipped when
  `changes` succeeded and printed `code=false` (`scripts/ci-test-gate.sh:2-7`,
  `scripts/ci-test-gate.sh:9-15`).
- A skip counts as passing only on that one docs-only case. Any other skip, a failure or a cancel
  fails, and so does input that is not a needs object with at least one test job
  (`scripts/ci-test-gate.sh:14-15`, `scripts/ci-test-gate.sh:9`, `scripts/ci-test-gate.sh:12`).
- The `test` job is the one check that reports on the macOS test set. It needs `changes`,
  `test-core`, `test-mask-e2e` and each `test-slow-*` job, and runs on `always()` so a failed or
  cancelled job makes it fail instead of skip (`ci.yml:164-171`, `ci.yml:170`).

## Flow

1. `ci.yml` runs on a push to `main` and on every pull request to `main`; a push to `main` ignores
   `site/**` entirely (`ci.yml:3-8`), so a site-only push starts no CI run at all. Concurrency
   cancels an in-progress run for the same ref when a newer one starts (`ci.yml:10-12`).
2. On a pull request, the `changes` job checks out with `fetch-depth: 2` so the merge commit and
   its first parent are present (`ci.yml:26-29`). It classifies only when the event is
   `pull_request` and `HEAD^2` exists, then runs
   `git -c core.quotepath=false diff --name-only --no-renames HEAD^1 HEAD` and pipes the paths
   through `scripts/ci-changes.sh`, appending its `code=...` line to `$GITHUB_OUTPUT`
   (`ci.yml:30-36`).
3. For any other event, or a pull request checkout with no `HEAD^2`, the step writes `code=true`
   directly (`ci.yml:37-38`). A push to `main` therefore always counts as code, as the job comment
   says (`ci.yml:19-20`).
4. Inside the classifier, a path counts as documentation when it matches `docs/*`, `site/*` or
   `*.md` (`scripts/ci-changes.sh:24`). POSIX `case` patterns let `*` match `/`, so those arms cover
   every depth (`scripts/ci-changes.sh:20`).
5. These exceptions count as code ahead of the documentation arms: anything under `Sources/`,
   `Tests/`, `plugin/`, `scripts/` or `.github/`, any `Package.*` or `*/Package.*` file, plus
   `README.md`, `CHANGELOG.md` and `site/src/content/docs/*.md` (`scripts/ci-changes.sh:22-23`).
   The comment gives the reason for the last group: `swift test` reads those files
   (`scripts/ci-changes.sh:7-11`).
6. Every other path, and an empty input, prints `code=true` (`scripts/ci-changes.sh:25`,
   `scripts/ci-changes.sh:29-30`).
7. The macOS jobs `test-core`, `test-slow-banding`, `test-slow-mask`, `test-slow-redact` and
   `test-mask-e2e` need `changes` and carry the same `if:`:
   `!cancelled() && (needs.changes.result != 'success' || needs.changes.outputs.code != 'false')`
   (`ci.yml:41-45`, `ci.yml:104-106`, `ci.yml:116-118`, `ci.yml:130-132`, `ci.yml:148-150`). The
   expression runs them when the classifier did not succeed or found code, as long as the run
   itself was not cancelled. A run-wide cancel (by hand, or by `cancel-in-progress` at
   `ci.yml:10-12`) makes `!cancelled()` false, so they skip (a job already running ends `cancelled`), and the `test` job, which runs on
   `always()` (`ci.yml:171`), fails the gate, unless `changes` had already succeeded with
   `code=false`: then those skips count as passing (`scripts/ci-test-gate.sh:10`, `:14`).
8. The `test` job needs those jobs and runs the gate with `NEEDS: ${{ toJSON(needs) }}`
   (`ci.yml:169-179`). The gate treats a job as passing when its result is `success`, or when its
   result is `skipped` and `changes.result` is `success` with `changes.outputs.code` equal to
   `false` (`scripts/ci-test-gate.sh:10`, `scripts/ci-test-gate.sh:13-15`).
9. `scripts/check-workflows.sh` holds the wiring: `test-core` must need `changes` and carry that
   exact gate (`scripts/check-workflows.sh:62`, `scripts/check-workflows.sh:82-84`), each
   `test-slow-*` job must need `changes` and carry the same gate (`scripts/check-workflows.sh:132-133`),
   `test-mask-e2e` must do the same (`scripts/check-workflows.sh:201-202`), and `test` must need
   exactly `changes`, `test-core`, `test-mask-e2e` and the `test-slow-*` jobs, run on `always()` and
   on `ubuntu-latest`, with a 1 to 15 minute limit and exactly one run step for the gate with the
   `NEEDS` env (`scripts/check-workflows.sh:229-242`).
10. The jobs outside this path have no `needs` on `changes`, so they run on docs-only pull requests
    too: `windows-core` (`ci.yml:186`), `windows-cookie-fuzz` (`ci.yml:248`), `checks`
    (`ci.yml:274`) and `plugin-and-mcp` (`ci.yml:300`).

## Edge cases

- **Depth in docs and site paths.** `docs/*` and `site/*` match any depth, so `docs/analysis/x.md`,
  `docs/site-colors.txt` and `site/src/components/Hero.astro` are documentation-only
  (`scripts/ci-changes.sh:20-24`; tests `scripts/test-ci-changes.sh:19-25`).
- **Any `.md` outside the exceptions is documentation**, including `mcp/README.md`
  (`scripts/test-ci-changes.sh:25`) and `site/src/content/docs/guides/deep.mdx`
  (`scripts/test-ci-changes.sh:26`). `.mdx` is not in the exception list and falls through to
  `site/*`.
- **`site/src/content/docs/*.md` is code** because `swift test` reads those files
  (`scripts/ci-changes.sh:10-11`, `scripts/ci-changes.sh:23`; test
  `scripts/test-ci-changes.sh:42`). POSIX `*` matches `/`, so a nested `.md` such as
  `site/src/content/docs/guides/x.md` also counts as code, while the sweep reads only the direct
  children of that folder (`Tests/CheapshotPortableTests/CookieChainDifferentialTests.swift:412-414`).
  That over-classifies, which runs the Mac jobs for a file the sweep does not read, and never
  under-classifies.
- **`README.md` and `CHANGELOG.md` are code** (`scripts/ci-changes.sh:23`; tests
  `scripts/test-ci-changes.sh:40-41`) because the repo text sweep reads them
  (`Tests/CheapshotPortableTests/CookieChainDifferentialTests.swift:411`).
- **`Package.*` and `*/Package.*` are code**, which covers `Package.swift` and `Package.resolved`
  at the root and a `Package.*` file at any depth, including under `docs/`, since that arm comes
  before `docs/*` (`scripts/ci-changes.sh:22-24`; tests `scripts/test-ci-changes.sh:36-37`).
- **Anything else is code**, so `Makefile`, `mcp/package.json`, an unknown top-level folder and an
  uppercase folder such as `DOCS/x.txt` all fail open to code (`scripts/ci-changes.sh:25`; tests
  `scripts/test-ci-changes.sh:38-39`).
- **No input fails open.** An empty input, and input that is only blank lines, prints `code=true`
  (`scripts/ci-changes.sh:17-18`, `scripts/ci-changes.sh:29-30`; test
  `scripts/test-ci-changes.sh:47`).
- **Missing `HEAD^2` fails open.** A pull request checkout without a merge commit writes
  `code=true` (`ci.yml:35-38`), so the tests run.
- **Renames are split.** `--no-renames` makes a rename appear as a deletion plus an addition, so
  both paths are classified (`ci.yml:36`). Deleting a file is also a changed path, so deleting a
  `Sources/` file counts as code.
- **Quoted paths.** `core.quotepath=false` keeps non-ASCII names literal so the `*.md` arm can
  match them (`ci.yml:36`). A name with control characters is still quoted by git and falls to the
  `*)` arm as code (`scripts/ci-changes.sh:25`).
- **No trimming.** The loop does not strip spaces or carriage returns (`scripts/ci-changes.sh:17`),
  so a padded path can land on a different arm. ` docs/x.md` still matches `*.md` and
  `docs/x.md\r` still matches `docs/*`, so both stay documentation, while ` Sources/a.md` misses
  the `Sources/*` exception and counts as documentation too (`scripts/ci-changes.sh:22-24`).
  `git diff --name-only` on the runner emits neither padding, so this is latent.
- **Classifier failure runs the tests.** If `changes` does not succeed, `needs.changes.result`
  is not `success` and every macOS job runs (`ci.yml:44-45`), unless the whole run was cancelled:
  then `!cancelled()` is false and they skip (`ci.yml:45`, `ci.yml:10-12`). The gate does not count a skip in
  that case (`scripts/ci-test-gate.sh:10`; test `scripts/test-ci-test-gate.sh:22-23`).
- **A skipped job on a code pull request fails the gate** (`scripts/test-ci-test-gate.sh:25-26`).
- **A missing `changes` entry is not required.** The gate excludes `changes` from the job list and
  never asserts that the entry exists (`scripts/ci-test-gate.sh:11`), so a `NEEDS` with no
  `changes` key and every test job `success` passes. With a skipped job it fails, because the docs
  condition is false (test `scripts/test-ci-test-gate.sh:34`).
- **Every entry besides `changes` is treated as a test job.** A non-test job added to `test`'s
  `needs` would have to be `success`, or `skipped` on a docs-only pull request, or the gate fails
  (`scripts/ci-test-gate.sh:11-15`). `check-workflows.sh` currently requires `needs` to be exactly
  `changes` plus the test jobs (`scripts/check-workflows.sh:229-231`).
- **Malformed input fails closed.** Blank, empty or non-JSON `NEEDS` exits 1
  (`scripts/ci-test-gate.sh:17-19`; tests `scripts/test-ci-test-gate.sh:35-37`), and a job with no
  result reads `missing` and fails (`scripts/ci-test-gate.sh:13`; test
  `scripts/test-ci-test-gate.sh:38`).
- **`jq` stderr is captured.** The command folds stderr into `out` and exits on a non-zero status
  (`scripts/ci-test-gate.sh:17`), and any line starting with `FAIL` makes the gate exit 1
  (`scripts/ci-test-gate.sh:21-22`).
- **The aggregate job reports, not skips.** `always()` keeps it running after a failure or cancel
  so it fails rather than reporting Success as a skip (`ci.yml:166-171`).
- **Fork pull requests.** The runner expression sends pull requests from forks to `macos-latest`
  for `test-core` and the slow jobs (`ci.yml:48`, `ci.yml:107`, `ci.yml:119`, `ci.yml:133`), but a
  pull request run uses the pull request's own copy of `ci.yml`, so a fork can name any runner
  label (`ci.yml:89-93`). `test-mask-e2e` is always `macos-latest` (`ci.yml:151`).
- **The `changes` job has no time limit** (`ci.yml:21-22` carries no `timeout-minutes`), so a hung
  checkout or diff falls back to GitHub's 6-hour default.

## Test coverage

- `scripts/test-ci-changes.sh` drives the classifier directly through its `expect` helper
  (`scripts/test-ci-changes.sh:8-16`). It covers docs-only inputs (`scripts/test-ci-changes.sh:19-28`),
  code inputs including `Sources/`, a `Tests/` README, `plugin/`, `scripts/`, `.github/`,
  `Package.swift`, `Package.resolved`, `Makefile`, `mcp/package.json`, `README.md`, `CHANGELOG.md`
  and `site/src/content/docs/ledger.md` (`scripts/test-ci-changes.sh:31-42`), a mixed input
  (`scripts/test-ci-changes.sh:44-45`) and empty input (`scripts/test-ci-changes.sh:47`).
- `scripts/test-ci-test-gate.sh` drives the gate through `NEEDS` with the `toJSON(needs)` shape
  (`scripts/test-ci-test-gate.sh:8-15`). It covers a code pull request with every job passed, a
  docs-only pull request with every job skipped, a failed classifier with every job passed, a
  failed or cancelled classifier with a skip, a skip on a code pull request, a failed or cancelled
  test job, a docs-only pull request with a failed or cancelled job, and the malformed inputs
  (`scripts/test-ci-test-gate.sh:17-38`).
- `scripts/check-workflows.sh` runs both tests (`scripts/check-workflows.sh:423-424`) and asserts
  the workflow wiring: the `changes` job must call `scripts/ci-changes.sh` and must not
  `continue-on-error` (`scripts/check-workflows.sh:68-69`), `test-core` must need `changes` and
  carry the exact gate (`scripts/check-workflows.sh:62`, `scripts/check-workflows.sh:82-84`), every
  `test-slow-*` job must need `changes`, carry the same gate, have a time limit and run exactly one
  suite through `scripts/run-slow-suite.sh` (`scripts/check-workflows.sh:132-145`), `test-mask-e2e`
  must carry the gate on `macos-latest` (`scripts/check-workflows.sh:200-214`), and `test` must
  have the exact needs list, `always()`, `ubuntu-latest`, a 1 to 15 minute limit and exactly one
  gate step with the `NEEDS` env (`scripts/check-workflows.sh:229-242`).
- The workflow's own classify step is not tested end to end. No test drives `ci.yml:34-39` with a
  stubbed `EVENT` or a missing `HEAD^2`; `check-workflows.sh` only checks that the script name
  appears in the job and that the job does not `continue-on-error`
  (`scripts/check-workflows.sh:68-69`), not the `git diff` command or the `else` branch.
- The gate tests do not cover a `NEEDS` with no `changes` entry and every job `success`, which
  passes (`scripts/ci-test-gate.sh:11`), nor a `NEEDS` with a non-test job that skipped.
- The classifier tests do not cover a nested `site/src/content/docs/*.md`, a renamed pair, a
  deleted path, an uppercase `.MD` or a path with a leading or trailing space or carriage return.
  A nested site content `.md` and an uppercase `.MD` outside `docs/` and `site/` count as code; a padded path can count as
  documentation (see "No trimming" above).

## Follow-ups

- **Gate does not require the `changes` entry.** A `NEEDS` with no `changes` key and every test job
  `success` passes (`scripts/ci-test-gate.sh:11`). `check-workflows.sh` keeps `needs` exact today
  (`scripts/check-workflows.sh:229-231`), so this is latent, not live.
- **No time limit on `changes`.** The job has none (`ci.yml:21-22`), so a hung step holds the
  Ubuntu runner for the 6-hour default. `docs/analysis/ci-inventory.md` already lists it among the
  jobs without a timeout.
- **Nested site content `.md` runs the Mac jobs for a file the sweep skips.** `site/src/content/docs/*.md`
  matches any depth (`scripts/ci-changes.sh:23`, `scripts/ci-changes.sh:20`), while the sweep reads
  only direct children (`Tests/CheapshotPortableTests/CookieChainDifferentialTests.swift:412-414`).
  Narrowing the arm would need a direct-child test; leaving it over-classifies, which is safe.
- **The classify step has no test.** A future edit to `ci.yml:34-39` could break pull request
  classification and only a live run would show it. `check-workflows.sh` checks the script name and
  the no-continue-on-error rule (`scripts/check-workflows.sh:68-69`), not the event check, the
  `HEAD^2` guard or the `--no-renames` diff.
- **Docs-only pull requests still spend Windows and Ubuntu runners.** `windows-core`,
  `windows-cookie-fuzz`, `checks` and `plugin-and-mcp` have no `needs` on `changes`
  (`ci.yml:186`, `ci.yml:248`, `ci.yml:274`, `ci.yml:300`), so they run on every docs-only pull
  request. That is by design in the current tree, but it is the remaining cost of the docs-only
  path.
