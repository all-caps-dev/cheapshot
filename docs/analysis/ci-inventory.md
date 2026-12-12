# CI inventory

Read-only inventory of every workflow file in `.github/workflows`, checked against the current tree origin/main `6f0ac742` (2026-12-06). Seven files, 24 jobs. Nothing here changes a workflow.

Since 2026-12-12, `windows-core` and `windows-cookie-fuzz` run from `windows-weekly.yml`, Fridays at 23:17 UTC and by hand (`workflow_dispatch`), not on pull requests or pushes to main; the rows below and their `ci.yml` line numbers describe the tree as inventoried.

Which checks GitHub requires before a merge lives in branch protection, not in these files, so this inventory reports what each workflow runs and what it gates internally. The workflow files cannot show the repo's required-check list.

## Summary

- **PR gate:** `ci.yml` runs on every pull request to `main` (`ci.yml:7-8`). Its macOS test jobs are gated by a docs-only classifier (`ci.yml:21-39`), and its `test` job (`ci.yml:169`) is the single aggregate check that reports success only when every macOS test job passed or was skipped on a docs-only PR (`ci.yml:164-168`). `windows-core`, `windows-cookie-fuzz`, `checks` and `plugin-and-mcp` also run on PRs; the comment at `ci.yml:245-246` says the Windows jobs are not part of that required test check.
- **Main push:** `ci.yml` runs on pushes to `main` with `site/**` ignored (`ci.yml:3-6`). `pages.yml` runs on pushes to `main` that touch site or site-check paths and deploys GitHub Pages (`pages.yml:3-8`).
- **Tag releases:** `release.yml` runs on `v*` tags and builds, signs, notarizes and publishes a GitHub Release, then bumps the Homebrew tap (`release.yml:9-11`). `npm-publish.yml` runs on `mcp-v*` tags and publishes the MCP package to npm with provenance (`npm-publish.yml:8-10`).
- **No pull-request trigger:** all four `ios-core.yml` jobs (schedule and manual dispatch only, `ios-core.yml:13-18`), `npm-publish.yml` publish, the three `pages.yml` jobs and the three `release.yml` jobs.
- **No timeout:** 12 of 24 jobs set no `timeout-minutes`, so they fall back to GitHub's 6-hour default: `changes`, `checks`, `plugin-and-mcp`, `review`, `second-review`, `publish`, `check`, `build`, `deploy`, `secrets`, `release` and `tap`.
- **Action pinning:** 4 of 33 `uses:` lines (three distinct actions) are pinned to a commit SHA, all in `ci.yml`'s two Windows jobs. The other 29 use floating version tags such as `@v4`, `@v6` and `@v1`.

## Jobs

| Job | Workflow | Trigger | Runner | Timeout | Gates / what it runs |
|---|---|---|---|---|---|
| `changes` | `ci.yml` | push to main and pull requests to main (`ci.yml:3-8`) | `ubuntu-latest` (`ci.yml:22`) | none (`ci.yml:21`) | Path classifier; prints `code=false` for docs-only PRs and feeds the test jobs' `if` (`ci.yml:21-39`). Fails open. |
| `test-core` | `ci.yml` | push to main and pull requests to main (`ci.yml:3-8`) | `MACOS_RUNNER` JSON labels when set, else `macos-latest`; fork PRs always `macos-latest` (`ci.yml:48`) | 60 min (`ci.yml:52`) | Gating macOS suite minus the slow suites, redact portable per-suite floors, `make build check`, Homebrew formula check (`ci.yml:41-75`). |
| `test-slow-banding` | `ci.yml` | push to main and pull requests to main (`ci.yml:3-8`) | same `MACOS_RUNNER` expression (`ci.yml:107`) | 45 min (`ci.yml:108`) | Gating `OCRBandingTests` with its floor (`ci.yml:104-114`). |
| `test-slow-mask` | `ci.yml` | push to main and pull requests to main (`ci.yml:3-8`) | same `MACOS_RUNNER` expression (`ci.yml:119`) | 45 min (`ci.yml:120`) | Gating `MaskDifferentialTests` with its floor (`ci.yml:116-126`). |
| `test-slow-redact` | `ci.yml` | push to main and pull requests to main (`ci.yml:3-8`) | same `MACOS_RUNNER` expression (`ci.yml:133`) | 45 min (`ci.yml:134`) | Gating `RedactLargePageTests` with its floor (`ci.yml:130-140`). |
| `test-mask-e2e` | `ci.yml` | push to main and pull requests to main (`ci.yml:3-8`) | `macos-latest` only (`ci.yml:151`) | 45 min (`ci.yml:152`) | Gating end-to-end mask, Read hook and metadata strip via headless Chrome; installs exiftool (`ci.yml:148-162`). |
| `test` | `ci.yml` | push to main and pull requests to main (`ci.yml:3-8`) | `ubuntu-latest` (`ci.yml:172`) | 5 min (`ci.yml:173`) | The aggregate macOS test check; `scripts/ci-test-gate.sh` reads the needs results (`ci.yml:164-179`). |
| `windows-core` | `ci.yml` | push to main and pull requests to main (`ci.yml:3-8`) | `windows-latest` (`ci.yml:187`) | 30 min (`ci.yml:191`) | Gating Windows portable build, redaction and ledger suites, redact portable floors; layout/tokens tests and the OCR probe are non-gating (`ci.yml:186-241`). |
| `windows-cookie-fuzz` | `ci.yml` | push to main and pull requests to main (`ci.yml:3-8`) | `windows-latest` (`ci.yml:249`) | 45 min (`ci.yml:254`) | Gating Cookie differential fuzz with floor 5; not part of the required test check (`ci.yml:248-272`). |
| `checks` | `ci.yml` | push to main and pull requests to main (`ci.yml:3-8`) | `ubuntu-latest` (`ci.yml:275`) | none (`ci.yml:274`) | License, workflow, Catalyst guard, README, docling-save and golden-number checks (`ci.yml:274-298`). |
| `plugin-and-mcp` | `ci.yml` | push to main and pull requests to main (`ci.yml:3-8`) | `ubuntu-latest` (`ci.yml:301`) | none (`ci.yml:300`) | Plugin manifests, hook, status line and MCP package checks (`ci.yml:300-312`). |
| `review` | `claude-review.yml` | pull request opened, ready for review or reopened (`claude-review.yml:3-5`); forks skipped (`claude-review.yml:11-13`) | `ubuntu-latest` (`claude-review.yml:14`) | none (`claude-review.yml:8`) | Claude PR review, inline and top-level comments; advisory, no status gate (`claude-review.yml:8-56`). |
| `second-review` | `claude-second-review.yml` | pull request synchronize (`claude-second-review.yml:26-28`); forks skipped (`claude-second-review.yml:32-34`) | `ubuntu-latest` (`claude-second-review.yml:35`) | none (`claude-second-review.yml:31`) | One follow-up Claude review per PR after the first review finished; marker-gated and advisory (`claude-second-review.yml:31-202`). |
| `ios-core` | `ios-core.yml` | schedule `17 10 * * *` and manual dispatch (`ios-core.yml:13-18`) | `macos-latest` (`ios-core.yml:35`) | 50 min (`ios-core.yml:39`) | iOS device and Simulator build plus Core tests; gates nothing (`ios-core.yml:34-47`). |
| `ios-slow-banding` | `ios-core.yml` | schedule and manual dispatch (`ios-core.yml:13-18`) | `macos-latest` (`ios-core.yml:50`) | 60 min (`ios-core.yml:51`) | `OCRBandingTests` on iOS; gates nothing (`ios-core.yml:49-57`). |
| `ios-slow-mask` | `ios-core.yml` | schedule and manual dispatch (`ios-core.yml:13-18`) | `macos-latest` (`ios-core.yml:60`) | 60 min (`ios-core.yml:61`) | `MaskDifferentialTests` on iOS; gates nothing (`ios-core.yml:59-67`). |
| `ios-slow-redact` | `ios-core.yml` | schedule and manual dispatch (`ios-core.yml:13-18`) | `macos-latest` (`ios-core.yml:70`) | 60 min (`ios-core.yml:71`) | `RedactLargePageTests` on iOS; gates nothing (`ios-core.yml:69-77`). |
| `publish` | `npm-publish.yml` | push tag matching `mcp-v*` (`npm-publish.yml:8-10`) | `ubuntu-latest` (`npm-publish.yml:18`) | none (`npm-publish.yml:17`) | Tag/version check, MCP build and test, npm publish with provenance (`npm-publish.yml:17-47`). |
| `check` | `pages.yml` | push to main on site paths and manual dispatch (`pages.yml:3-8`) | `ubuntu-latest` (`pages.yml:17`) | none (`pages.yml:16`) | Site check before the Pages build (`pages.yml:16-26`). |
| `build` | `pages.yml` | push to main on site paths and manual dispatch (`pages.yml:3-8`) | `ubuntu-latest` (`pages.yml:30`) | none (`pages.yml:28`) | Astro build via `withastro/action` (`pages.yml:28-36`). |
| `deploy` | `pages.yml` | push to main on site paths and manual dispatch (`pages.yml:3-8`) | `ubuntu-latest` (`pages.yml:40`) | none (`pages.yml:38`) | GitHub Pages deployment (`pages.yml:38-46`). |
| `secrets` | `release.yml` | push tag matching `v*` (`release.yml:9-11`) | `ubuntu-latest` (`release.yml:20`) | none (`release.yml:19`) | Probes for the signing secrets and `COMMITTER_TOKEN` and exposes two outputs (`release.yml:19-32`). |
| `release` | `release.yml` | push tag matching `v*` (`release.yml:9-11`) | `macos-latest` (`release.yml:36`) | none (`release.yml:34`) | Universal build, optional sign and notarize, checksum and GitHub Release (`release.yml:34-110`). |
| `tap` | `release.yml` | push tag matching `v*` (`release.yml:9-11`) | `ubuntu-latest` (`release.yml:122`) | none (`release.yml:119`) | Renders and pushes the Homebrew formula when `COMMITTER_TOKEN` is set and the tag is not a prerelease (`release.yml:119-173`). |

## Jobs that skip pull requests or have no timeout

**Never run on a pull request (11 jobs):**

| Job | Workflow | Trigger | Why it is PR-exempt |
|---|---|---|---|
| `ios-core` | `ios-core.yml` | schedule and manual dispatch (`ios-core.yml:13-18`) | Moved off PRs to free hosted macOS runners; gates nothing (`ios-core.yml:4-12`). |
| `ios-slow-banding` | `ios-core.yml` | schedule and manual dispatch (`ios-core.yml:13-18`) | Same daily-only rule (`ios-core.yml:31-32`). |
| `ios-slow-mask` | `ios-core.yml` | schedule and manual dispatch (`ios-core.yml:13-18`) | Same daily-only rule (`ios-core.yml:31-32`). |
| `ios-slow-redact` | `ios-core.yml` | schedule and manual dispatch (`ios-core.yml:13-18`) | Same daily-only rule (`ios-core.yml:31-32`). |
| `publish` | `npm-publish.yml` | tag push (`npm-publish.yml:8-10`) | Publishes only on a version tag. |
| `check` | `pages.yml` | push to main and manual dispatch (`pages.yml:3-8`) | Site deploy path only. |
| `build` | `pages.yml` | push to main and manual dispatch (`pages.yml:3-8`) | Site deploy path only. |
| `deploy` | `pages.yml` | push to main and manual dispatch (`pages.yml:3-8`) | Site deploy path only. |
| `secrets` | `release.yml` | tag push (`release.yml:9-11`) | Release path only. |
| `release` | `release.yml` | tag push (`release.yml:9-11`) | Release path only. |
| `tap` | `release.yml` | tag push (`release.yml:9-11`) | Release path only. |

Two PR workflows run on PRs but skip some: `review` and `second-review` skip draft pull requests and pull requests from forks, because forks get no secrets (`claude-review.yml:9-13`, `claude-second-review.yml:23-34`). `ci.yml`'s macOS test jobs keep fork PRs on `macos-latest`, but a fork's own copy of the workflow file decides its runner labels, so the repo's fork approval settings and runner registration do the real containment (`ci.yml:89-93`).

**No `timeout-minutes` set (12 jobs, GitHub's 6-hour default applies):**

| Job | Workflow | Runner | Job line |
|---|---|---|---|
| `changes` | `ci.yml` | `ubuntu-latest` (`ci.yml:22`) | `ci.yml:21` |
| `checks` | `ci.yml` | `ubuntu-latest` (`ci.yml:275`) | `ci.yml:274` |
| `plugin-and-mcp` | `ci.yml` | `ubuntu-latest` (`ci.yml:301`) | `ci.yml:300` |
| `review` | `claude-review.yml` | `ubuntu-latest` (`claude-review.yml:14`) | `claude-review.yml:8` |
| `second-review` | `claude-second-review.yml` | `ubuntu-latest` (`claude-second-review.yml:35`) | `claude-second-review.yml:31` |
| `publish` | `npm-publish.yml` | `ubuntu-latest` (`npm-publish.yml:18`) | `npm-publish.yml:17` |
| `check` | `pages.yml` | `ubuntu-latest` (`pages.yml:17`) | `pages.yml:16` |
| `build` | `pages.yml` | `ubuntu-latest` (`pages.yml:30`) | `pages.yml:28` |
| `deploy` | `pages.yml` | `ubuntu-latest` (`pages.yml:40`) | `pages.yml:38` |
| `secrets` | `release.yml` | `ubuntu-latest` (`release.yml:20`) | `release.yml:19` |
| `release` | `release.yml` | `macos-latest` (`release.yml:36`) | `release.yml:34` |
| `tap` | `release.yml` | `ubuntu-latest` (`release.yml:122`) | `release.yml:119` |

## Follow-ups

Advisory only; no workflow or source file was changed for this card.

1. **Pin the remaining actions to a commit SHA.** Only `actions/checkout` (`ci.yml:200`), `compnerd/gha-setup-swift` (`ci.yml:202`, `ci.yml:264`) and `actions/setup-dotnet` (`ci.yml:232`) are SHA-pinned. Even `windows-cookie-fuzz` pins `gha-setup-swift` but checks out with a floating `actions/checkout@v4` (`ci.yml:262`), unlike `windows-core`. The other 29 `uses:` lines float on tags: `actions/checkout@v4` and `@v6`, `actions/setup-node@v4`, `anthropics/claude-code-action@v1`, `withastro/action@v6`, `actions/deploy-pages@v5` and `softprops/action-gh-release@v2`. A moved tag changes what runs on a PR, including the two Claude review jobs that hold write tokens and secrets.
2. **Add `timeout-minutes` to the 12 jobs listed above.** The two Claude review jobs are the longest unbounded ones: `claude-code-action` is capped at 40 turns (`claude-review.yml:55`, `claude-second-review.yml:169`) but a hung API call can still hold a runner for the 6-hour default.
3. **`release.yml` `release` job has no timeout and runs on `macos-latest`.** It builds, signs, notarizes and uploads; notarization already has a 30-minute internal wait (`release.yml:74`), but the job itself is unbounded.
4. **`pages.yml` `deploy` has no timeout and no `needs`-level guard beyond `build`.** A stalled Pages deployment holds a runner up to 6 hours.
5. **`ios-core.yml` daily runs are red until CHE-497 is fixed** (`ios-core.yml:9-11`). A new iOS break looks the same as the known five Simulator failures, so the scheduled job gives no new signal until that is cleared.
6. **Required-check list is invisible in the repo.** The workflow comments say `test` is the aggregate macOS check and that the Windows jobs are not part of it (`ci.yml:164-168`, `ci.yml:245-246`), but which jobs GitHub actually requires before merge is a branch-protection setting. Worth recording next to this inventory if it ever matters.
7. **`ci.yml` runs on `main` pushes with `site/**` ignored (`ci.yml:6`)**, so a site-only change to main gets no Swift CI; `pages.yml` covers it instead. That split is intentional but worth knowing when a red main build is traced.
