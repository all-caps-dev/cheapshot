# Workflows inventory: triggers, permissions, secrets and runners

Card CHE-592. Advisory, read-only. Every workflow in `.github/workflows/` was read in full and
nothing under `.github/workflows/` was changed. Scope: no reviewed commit; every citation is checked against
the current tree origin/main e5a2ec19 (review pass, 2026-12-07). The build ran on f9e4fb7c; no
workflow file changed between the two. Secrets are named by their variable name only.

The merged `docs/analysis/ci-inventory.md` already lists every job's trigger, runner, timeout and
action pinning. This file adds what that one does not carry: per-workflow permissions, OIDC use,
stored secrets, and the concurrency gaps. Items both files carry are marked "(also in
ci-inventory.md)".

## Summary

Seven workflows exist. Four react to pull requests or pushes to `main`, two react only to tags, and
one runs on a daily schedule plus manual dispatch. Four of them mint an OIDC token
(`id-token: write`): the two Claude review workflows, npm publish and the docs site deploy. Only
`release.yml` asks for `contents: write`, and it is the only workflow that touches a second
repository (the Homebrew tap). Eight stored secrets are in play: `CLAUDE_CODE_OAUTH_TOKEN`, shared by
both Claude review workflows, and the six Apple signing values plus `COMMITTER_TOKEN` in
`release.yml`. npm publishing stores no token; it relies on OIDC trusted publishing
(`.github/workflows/npm-publish.yml:3-6`). Runner use is mixed: `ubuntu-latest`, `macos-latest`,
`windows-latest`, and a repo variable `MACOS_RUNNER` that can move the macOS test jobs onto
self-hosted mini runners (`.github/workflows/ci.yml:48`).

TLDR: the two Claude review workflows and `release.yml` are the only workflows that read stored
secrets (npm publish uses OIDC instead), and `release.yml` is the only one that writes to another
GitHub repository.

## Workflows

One row per workflow file. Each cell cites the line that establishes it.

| Workflow | Triggers | Permissions | Secrets | Runner |
|---|---|---|---|---|
| `ci.yml` | `push` to `main`, ignoring `site/**` (`.github/workflows/ci.yml:4-6`); `pull_request` to `main` (`.github/workflows/ci.yml:7-8`) | Workflow-level `contents: read` only (`.github/workflows/ci.yml:14-15`); no job overrides it | None. `vars.MACOS_RUNNER` is a repo variable, not a secret (`.github/workflows/ci.yml:48`); `github.token` is the automatic token, not a stored secret | `ubuntu-latest` for `changes`, `test`, `checks`, `plugin-and-mcp` (`.github/workflows/ci.yml:22`, `:172`, `:275`, `:301`); macOS via the `MACOS_RUNNER`/`macos-latest` expression for `test-core` and the three `test-slow-*` jobs (`.github/workflows/ci.yml:48`, `:107`, `:119`, `:133`); `macos-latest` for `test-mask-e2e` (`.github/workflows/ci.yml:151`); `windows-latest` for `windows-core` and `windows-cookie-fuzz` (`.github/workflows/ci.yml:187`, `:249`) |
| `claude-review.yml` | `pull_request` types `opened`, `ready_for_review`, `reopened` (`.github/workflows/claude-review.yml:3-5`) | Job-level `contents: read`, `pull-requests: write`, `id-token: write` (`.github/workflows/claude-review.yml:15-18`) | `CLAUDE_CODE_OAUTH_TOKEN` (`.github/workflows/claude-review.yml:28`) | `ubuntu-latest` (`.github/workflows/claude-review.yml:14`) |
| `claude-second-review.yml` | `pull_request` type `synchronize` (`.github/workflows/claude-second-review.yml:26-28`) | Job-level `contents: read`, `pull-requests: write`, `id-token: write`, `actions: read` (`.github/workflows/claude-second-review.yml:43-47`) | `CLAUDE_CODE_OAUTH_TOKEN` (`.github/workflows/claude-second-review.yml:136`); `github.token` as `GH_TOKEN`, automatic, not stored (`.github/workflows/claude-second-review.yml:55`, `:184`) | `ubuntu-latest` (`.github/workflows/claude-second-review.yml:35`) |
| `ios-core.yml` | `schedule` cron `17 10 * * *` (`.github/workflows/ios-core.yml:14-17`); `workflow_dispatch` (`.github/workflows/ios-core.yml:18`) | Workflow-level `contents: read` (`.github/workflows/ios-core.yml:20-21`) | None | `macos-latest` for `ios-core` and each `ios-slow-*` job (`.github/workflows/ios-core.yml:35`, `:50`, `:60`, `:70`) |
| `npm-publish.yml` | `push` tags `mcp-v*` (`.github/workflows/npm-publish.yml:8-10`) | Workflow-level `id-token: write`, `contents: read` (`.github/workflows/npm-publish.yml:12-14`) | None stored; trusted publishing through OIDC, no npm token (`.github/workflows/npm-publish.yml:3-6`, `:47`) | `ubuntu-latest`, required for provenance (`.github/workflows/npm-publish.yml:17-18`) |
| `pages.yml` | `push` to `main` on site and site-support paths, plus this file and the site check scripts (`.github/workflows/pages.yml:3-7`); `workflow_dispatch` (`.github/workflows/pages.yml:8`) | Workflow-level `contents: read`, `pages: write`, `id-token: write` (`.github/workflows/pages.yml:10-13`) | None | `ubuntu-latest` for `check`, `build`, `deploy` (`.github/workflows/pages.yml:17`, `:30`, `:40`) |
| `release.yml` | `push` tags `v*` (`.github/workflows/release.yml:9-11`) | Workflow-level `contents: write` (`.github/workflows/release.yml:13-14`) | `BUILD_CERTIFICATE_BASE64`, `P12_PASSWORD`, `KEYCHAIN_PASSWORD`, `ASC_KEY_BASE64`, `ASC_KEY_ID`, `ASC_ISSUER` (`.github/workflows/release.yml:27`, used at `:46-48` and `:62-64`); `COMMITTER_TOKEN` (`.github/workflows/release.yml:28`, `:139`); `github.token` as `GH_TOKEN`, automatic, not stored (`.github/workflows/release.yml:129`) | `ubuntu-latest` for `secrets` and `tap` (`.github/workflows/release.yml:20`, `:122`); `macos-latest` for `release` (`.github/workflows/release.yml:36`) |

## Overlaps and gaps

### Overlaps

- Two Claude reviews per pull request. `claude-review.yml` fires once on open, ready or reopen
  (`.github/workflows/claude-review.yml:3-5`); `claude-second-review.yml` fires on a push after
  that first review finished and is gated to one run per PR by a marker comment
  (`.github/workflows/claude-second-review.yml:11-22`, `:69-73`). Both share `CLAUDE_CODE_OAUTH_TOKEN`
  and both skip fork PRs (`.github/workflows/claude-review.yml:11-13`,
  `.github/workflows/claude-second-review.yml:32-34`).
- The same slow suites run twice on different targets. `ci.yml` runs `OCRBandingTests`,
  `MaskDifferentialTests` and `RedactLargePageTests` on macOS for every PR
  (`.github/workflows/ci.yml:104-140`); `ios-core.yml` runs the same suites on iOS daily
  (`.github/workflows/ios-core.yml:49-77`). By design: `.github/workflows/ios-core.yml:31-32`.
- `ci.yml` ignores `site/**` (`.github/workflows/ci.yml:6`) while `pages.yml` is triggered by
  `site/**` (`.github/workflows/pages.yml:6`). A site-only change therefore reaches the docs site
  pipeline but not CI, by design.

### Gaps

- No pull request check for the docs site. `pages.yml` runs only on a push to `main` and on manual
  dispatch (`.github/workflows/pages.yml:3-8`), and `ci.yml` skips `site/**`
  (`.github/workflows/ci.yml:6`). A PR that breaks the site passes every PR check and fails only
  after merge.
- `ios-core.yml` gates nothing (also in ci-inventory.md). Its own header says it runs daily and by hand only and gates
  nothing (`.github/workflows/ios-core.yml:5-9`), and it is red every day until the five Simulator
  failures in CHE-497 are fixed (`.github/workflows/ios-core.yml:9-11`), so a new iOS break looks
  the same as the old ones.
- Fork pull requests get no Claude review and no macOS self-hosted run (also in ci-inventory.md). The review workflows skip
  forks because forks get no secrets (`.github/workflows/claude-review.yml:11-13`,
  `.github/workflows/claude-second-review.yml:32-34`); `ci.yml`'s macOS jobs fall back to
  `macos-latest` for forks, but a fork controls its own copy of the workflow file and can name any
  runner label (`.github/workflows/ci.yml:48`, `:89-93`).
- Action pinning is inconsistent (also in ci-inventory.md). `actions/checkout` is a floating tag at most call sites
  (`.github/workflows/ci.yml:26`, `:54`, `.github/workflows/release.yml:38`), a pinned SHA in one
  place (`.github/workflows/ci.yml:200`), and `@v6` in the review workflows
  (`.github/workflows/claude-review.yml:21`, `.github/workflows/claude-second-review.yml:125`).
  `compnerd/gha-setup-swift` and `setup-dotnet` are pinned to SHAs
  (`.github/workflows/ci.yml:202`, `:232`, `:264`), while `withastro/action`, `deploy-pages` and
  `softprops/action-gh-release` are tags (`.github/workflows/pages.yml:33`, `:46`,
  `.github/workflows/release.yml:102`).
- `pages.yml` has no concurrency group (`.github/workflows/pages.yml:1-46`), so two pushes to
  `main` close together can queue overlapping builds and deploys. `release.yml` likewise has no
  concurrency (`.github/workflows/release.yml:1-173`), so two tags pushed together run two tap
  jobs at once. The damage is bounded: the tap job refuses to move the formula down
  (`.github/workflows/release.yml:163-165`), and a second `git push` (`:173`) onto a tap that has
  moved fails as non-fast-forward, so a race fails one run rather than leaving the tap wrong.
- `release.yml` writes to `all-caps-dev/homebrew-tap` with `COMMITTER_TOKEN`
  (`.github/workflows/release.yml:143`, `:173`); this is the only cross-repository write in the
  set, and `COMMITTER_TOKEN` is the only stored secret that is a GitHub token.

## Follow-ups

Advisory only; none of these changes a workflow in this card.

1. Add a pull request check for the docs site, reusing `scripts/check-site.sh`
   (`.github/workflows/pages.yml:25-26`), so a site break fails before merge instead of after.
2. (Also in ci-inventory.md.) Track CHE-497, then decide whether `ios-core.yml` should gate anything or only alert; today it
   gates nothing and is red daily (`.github/workflows/ios-core.yml:5-11`).
3. (Also in ci-inventory.md.) Pin every action to a commit SHA, matching the four that
   already are (`.github/workflows/ci.yml:200`, `:202`, `:232`, `:264`).
4. Add a `concurrency` group to `pages.yml` and `release.yml` so overlapping pushes and tags
   serialize instead of racing.
5. Decide whether fork PRs should get a secret-free path: a site check needs no secret, and the
   macOS suite on `macos-latest` needs none either, but the Claude reviews cannot run without
   `CLAUDE_CODE_OAUTH_TOKEN` (`.github/workflows/claude-review.yml:28`).
6. Struck in review: the six Apple signing secrets and `COMMITTER_TOKEN` are already documented
   in `docs/release.md:11`, `:75-88` and `:124`, and the fallback to an ad-hoc signed zip
   (`.github/workflows/release.yml:3-7`) is not silent: the probe logs which groups are set
   (`.github/workflows/release.yml:32`).
