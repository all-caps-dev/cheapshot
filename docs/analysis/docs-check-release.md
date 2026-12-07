# Docs check: release.yml against the README release and install steps

Advisory read-only review. No workflow, script or doc is changed. Scope: `.github/workflows/release.yml`, `README.md` and `packaging/homebrew/README.md`, built on `f9e4fb7c` and rechecked in the Claude review against the current tree origin/main e5a2ec19 (also read: `Makefile`, `docs/release.md`); every file:line below is against that tree. `README.md` was reorganized on main after the build (#230), so its line numbers were moved to the current file. Related: `docs/analysis/docs-check-release-runbook.md` checks `docs/release.md` against the same workflow; this doc covers the user-facing READMEs instead.

## Summary

`.github/workflows/release.yml` builds a universal binary on a `v*` tag, optionally signs and notarizes it when six Apple secrets exist, uploads a zip plus its sha256 to a GitHub Release, and bumps the Homebrew tap from `packaging/homebrew/cheapshot.rb` when `COMMITTER_TOKEN` is set and the tag is stable. `README.md` documents the brew install and a from-source build; `packaging/homebrew/README.md` documents the formula render and the tap commit.

The two docs match the workflow on the install name, the tap repo and the formula render. One statement is wrong: `packaging/homebrew/README.md` says the tap job runs on every `v*` tag, when it is gated on a token and skips prereleases. The rest are omissions of low weight: the README never mentions the release zip, its checksum or the ad-hoc versus notarized split, which live only in the generated release note and in the maintainer runbook (`docs/release.md:31`).

## Matches

1. The brew install line agrees. `.github/workflows/release.yml:88` prints `brew install all-caps-dev/tap/cheapshot` in the ad-hoc release note, and `README.md:10` and `README.md:35` give the same command.
2. The tap repo agrees. `.github/workflows/release.yml:143` clones `all-caps-dev/homebrew-tap`, and `README.md:35` installs from `all-caps-dev/tap`, which resolves to that repo. `packaging/homebrew/README.md:3` also names `all-caps-dev/homebrew-tap` as the commit target.
3. The formula is the source of truth, as the doc says. `.github/workflows/release.yml:142` runs `scripts/render-formula.sh` on the tag and checksum, and `packaging/homebrew/README.md:3` says `cheapshot.rb` is the source of truth and the tap job renders it.
4. The whole formula is written, not just two fields. `.github/workflows/release.yml:112-114` says the render writes the whole formula from `packaging/homebrew/cheapshot.rb` and swaps in this release's url and checksum; `packaging/homebrew/README.md:3` says it prints that file with only `url` and `sha256` swapped.
5. The bump-action history agrees. `.github/workflows/release.yml:115-116` says `mislav/bump-homebrew-formula-action` was used up to v0.6.5 and changed only url and sha256, which lost `depends_on "jq"`; `packaging/homebrew/README.md:5` says the same and names v0.6.6 as the first render-written release.
6. The formula check runs in CI, as the doc says. `packaging/homebrew/README.md:3` says `scripts/check-formula.sh` (CI) checks the file and the rendered copy, and `.github/workflows/ci.yml:75` runs it. `release.yml` does not, but the doc names CI, not the release workflow.
7. The from-source build is the release's build. `.github/workflows/release.yml:41` runs `make build check`, and `README.md:37` says `make` produces the universal binary at `./cheapshot` for macOS 13 or newer. A bare `make` runs the same two targets, since `Makefile:12` is `all: build check`.

## Mismatches

1. (wrong) `packaging/homebrew/README.md:3` says the tap job runs "On every `v*` tag", but `.github/workflows/release.yml:121` gates it on `needs.secrets.outputs.tap == 'true' && !contains(github.ref_name, '-')`, and `.github/workflows/release.yml:28` sets that output only when `COMMITTER_TOKEN` is set. A tag with a `-` never reaches the tap, and a run without the token skips the bump. The same wording is in the comment at `scripts/render-formula.sh:4`.
2. (low, omission) The README never documents the release zip. `.github/workflows/release.yml:104-106` uploads `cheapshot-<tag>-macos.zip` and `cheapshot-<tag>-macos.zip.sha256`, and `.github/workflows/release.yml:96-99` writes the checksum. The Install section (`README.md:32-41`) lists only the brew install and the from-source build, so a reader of the README cannot learn that a direct download exists or how to verify it. The maintainer runbook names both assets (`docs/release.md:31`).
3. (low, omission) The README never documents the ad-hoc versus notarized split. `.github/workflows/release.yml:79-94` zips an ad-hoc signed binary when the secrets are absent, and its release note warns that a direct download is blocked on first launch; `.github/workflows/release.yml:59-77` signs and notarizes when the secrets exist. `README.md:32-41` gives only the brew line and the source build, so the caveat lives only in the generated release note. It matters only to someone who skips brew and downloads the zip.
4. (low, wording) `packaging/homebrew/README.md:3` says a change here "reaches brew users with the next release". That holds for the next stable release. A prerelease tag does not carry it (`.github/workflows/release.yml:121`), and the job fails instead of writing when the tag sorts below the tap's version or the tap's version cannot be read (`.github/workflows/release.yml:116-117`, `:144-165`); neither is a normal next release.

Struck or softened in the review (checked against the current tree):

- "The README's `make` is not the release's `make build check`": false. `Makefile:12` is `all: build check`, so `README.md:37`'s `make` runs exactly what `.github/workflows/release.yml:41` runs.
- "The README's MCP pin is not moved by this workflow" (`README.md:89`, `.github/workflows/npm-publish.yml:10`): not a mismatch. The README never says a `v*` tag moves the pin; the npm package has its own `mcp-v*` workflow by design.
- "The README never says a `-` tag is a prerelease" (`.github/workflows/release.yml:110`) and "never says the tap bump needs `COMMITTER_TOKEN`" (`.github/workflows/release.yml:121`): maintainer details, already in the release runbook (`docs/release.md:31` for prereleases, `docs/release.md:11` for the token). The user-facing README does not need them; mismatch 1 covers the one doc that states the trigger wrongly.

## Follow-ups

1. Correct `packaging/homebrew/README.md:3` (and the comment at `scripts/render-formula.sh:4`) to say the tap job runs on stable `v*` tags when `COMMITTER_TOKEN` is set, and that prerelease tags stay on the GitHub release (mismatch 1).
2. Optional: add one line to the README Install section (`README.md:32-41`) naming the release zip and its `.sha256`, and that the zip may be ad-hoc signed and blocked on first launch outside brew (`.github/workflows/release.yml:79-110`) (mismatches 2 and 3).
3. Optional: note the version guard from `.github/workflows/release.yml:116-117` and `:144-165` in `packaging/homebrew/README.md`, so a failed bump is not a surprise (mismatch 4).
4. Optional: align the wording of `.github/workflows/release.yml:112-114` ("Writes the whole formula, not only url and sha256") and `packaging/homebrew/README.md:3` ("with only `url` and `sha256` swapped"). The behavior agrees; one phrasing would keep a reader from reading them as contradictory.
