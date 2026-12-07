# Packaging inventory

Advisory only. Read-only static read of the tree at `a63fa96d`; every citation rechecked against the current tree, origin/main `e5a2ec19`, where the cited lines are unchanged. No source file changed. Every claim cites a `path:line` in that tree.

## Summary

`packaging/` holds one Homebrew formula and one short README, two files in total:

| Path | Lines | Purpose |
|---|---|---|
| `packaging/homebrew/cheapshot.rb` | 18 | Source of truth for the `all-caps-dev/homebrew-tap` formula; rendered into the tap on a release tag |
| `packaging/homebrew/README.md` | 5 | Human note on how the formula reaches the tap; read by no script |

The formula is consumed by four paths: `scripts/check-formula.sh:3` validates it in CI (`.github/workflows/ci.yml:75` runs that script), `scripts/render-formula.sh:16` renders it with the release url and checksum (`scripts/render-formula.sh:19-21` does the substitution), and the release workflow's `tap` job calls the render and writes the result to the tap (`.github/workflows/release.yml:142`, `.github/workflows/release.yml:166`). The runbook also copies it by hand when the tap secret is absent (`docs/release.md:124`) and uses it to seed a new tap (`docs/release.md:86`).

There is no packaging for any platform other than macOS: `packaging/` contains only the Homebrew formula, and the release asset is a notarized macOS zip (`.github/workflows/release.yml:101-106`). `scripts/check-workflows.sh:36` asserts that CI runs `scripts/check-formula.sh`, so the formula check is a gated CI step rather than an optional one.

## Files

### `packaging/homebrew/cheapshot.rb`

- Purpose: the canonical Homebrew formula for cheapshot, described as the source of truth at `packaging/homebrew/README.md:3` and `scripts/render-formula.sh:2`.
- Metadata: description at `packaging/homebrew/cheapshot.rb:2`, homepage at `:3`, license MIT at `:6`.
- Placeholder release coordinates: url pinned to `v0.6.6` at `packaging/homebrew/cheapshot.rb:4`, sha256 all zeros at `:5`. `scripts/render-formula.sh:17` and `scripts/render-formula.sh:21` replace both lines on render, so the placeholders never reach a brew user.
- Dependencies: `depends_on "jq"` at `packaging/homebrew/cheapshot.rb:8` (the plugin hook needs jq) and `depends_on macos: :ventura` at `:9`.
- Install and test: `bin.install "cheapshot"` at `packaging/homebrew/cheapshot.rb:12`; a version-agnostic test at `:16` (`assert_match version.to_s`).
- Readers:
  - `scripts/check-formula.sh:3` reads the file and checks it parses (`:5`), keeps the MIT license (`:6`), keeps the macOS floor (`:7`), keeps a valid release url (`:8`), keeps `depends_on "jq"` (`:10`) and keeps a `--version` test (`:11`). It then renders `v9.8.7` (`:14`) and asserts only url and sha256 changed (`:18`).
  - `scripts/render-formula.sh:16` sets `f=packaging/homebrew/cheapshot.rb`, requires exactly one url line and one sha256 line (`:19-20`), and emits the file with those two lines swapped (`:21`).
  - `.github/workflows/release.yml:142` runs `scripts/render-formula.sh "$TAG" "$SHA256"`; `.github/workflows/release.yml:166` copies the rendered output over the tap's formula. The job is gated on the tap secret and skips prerelease tags (`.github/workflows/release.yml:121`).
  - `.github/workflows/ci.yml:75` runs `scripts/check-formula.sh` as the `Homebrew formula check` step (`:72`), with the self-hosted style skip set at `.github/workflows/ci.yml:74`.
  - `scripts/check-workflows.sh:36` asserts that `ci.yml` runs `check-formula.sh`; `scripts/check-workflows.sh:17-21` asserts the release workflow renders the formula, refuses a downgrade, skips prereleases and fails on an unreadable tap version.
  - Human readers: `docs/release.md:86` seeds a tap from the file with `sed`, `docs/release.md:124` copies it by hand when `COMMITTER_TOKEN` is absent, and `docs/release.md:31` names it as the source the tap job writes from.
- Version coupling: the placeholder url at `packaging/homebrew/cheapshot.rb:4` reads `v0.6.6`, the same number as `Sources/CheapshotCore/Version.swift:8` in this tree. Nothing checks that the two agree; see Follow-ups.

### `packaging/homebrew/README.md`

- Purpose: a five line note aimed at a human maintainer. It says `cheapshot.rb` is the source of truth for the tap (`packaging/homebrew/README.md:3`), that `release.yml`'s tap job renders it on every `v*` tag (`:3`), that `scripts/check-formula.sh` checks both the file and the rendered copy (`:3`), and that `brew style` is skipped only on the self-hosted runner (`:3`). It records that up to v0.6.5 the tap was bumped by `mislav/bump-homebrew-formula-action`, which changed only url and sha256 (`packaging/homebrew/README.md:5`).
- Readers: none in code. No script or workflow opens it; the only other reference is the plan that created it (`docs/superpowers/plans/2026-09-13-phase-2-release-and-docs.md:337`).

## Unreferenced files

- `packaging/homebrew/README.md` is not read by any script or workflow. `grep -rn packaging` finds it only in the phase 2 plan (`docs/superpowers/plans/2026-09-13-phase-2-release-and-docs.md:337`) and in advisory reviews under `docs/analysis/` (for example `docs/analysis/review-PR-93.md:31`). It is maintainer documentation, so that is not a defect, but nothing enforces that its claims stay true.
- No other file under `packaging/` is unreferenced. `git ls-files packaging/` lists exactly the two files above, and `cheapshot.rb` is read by both scripts named in Files.

## Follow-ups

1. `packaging/homebrew/README.md:3` says the tap job renders "on every `v*` tag", but the job skips prerelease tags and runs only when the tap secret is set (`.github/workflows/release.yml:121`). The same "on every v* tag" wording is in the script header (`scripts/render-formula.sh:4`) and the 0.6.6 changelog entry (`CHANGELOG.md:177`), though that changelog entry goes on to say prerelease tags no longer reach the tap. Rewording the README and the script header to "on every final `v*` tag when the tap secret is set" would make them accurate.
2. Nothing ties the placeholder version at `packaging/homebrew/cheapshot.rb:4` to `Sources/CheapshotCore/Version.swift:8`, and `scripts/check-formula.sh:8` accepts any `vX.Y.Z` url. This is cosmetic for brew users, because the render replaces the url on every tap write (`scripts/render-formula.sh:21`) and the README calls it a placeholder (`packaging/homebrew/README.md:3`). It matters only to the hand paths in `docs/release.md` (next item). A version comparison in `scripts/check-formula.sh` is optional.
3. The tap seed step still assumes the formula reads `v0.5.0`: `docs/release.md:86` runs `sed 's/v0\.5\.0/v0.0.0/g'` on the formula, but the placeholder now reads `v0.6.6` (`packaging/homebrew/cheapshot.rb:4`), so the substitution matches nothing and a reseeded tap would start at v0.6.6 with an all-zero sha256 (`:5`). The step is a one-time setup and the tap already exists, so this is low severity; the seed should match any version (for example `s|/v[0-9.]*/|/v0.0.0/|`) or the step should say it is historical.
4. `packaging/homebrew/README.md:3` tells a maintainer to run `scripts/check-formula.sh` "on a Mac where you can write to Homebrew" after a formula change, because `brew style` may be skipped only on a self-hosted runner whose user cannot write to Homebrew's vendor folder (`scripts/check-formula.sh:29-31`, opted in by `.github/workflows/ci.yml:74`). The `test-core` job runs on the self-hosted runner for pushes and same-repo PRs and on `macos-latest` only for fork PRs (`.github/workflows/ci.yml:48`), so on the self-hosted runner CI does not style lint the formula; only a local run or a fork PR does. This is documented, not a defect, but a style regression can land green from a same-repo PR.
5. The formula is the only packaging artifact. There is no Linux or Windows package metadata in `packaging/`, and the release asset is macOS only (`.github/workflows/release.yml:104-106`). If a non-macOS install path is wanted later, it would need a new file here or a separate packaging folder.
6. `scripts/render-formula.sh:12` accepts prerelease tags, but the tap job never passes one (`.github/workflows/release.yml:121`). `scripts/check-formula.sh:14` only renders `v9.8.7`, so the prerelease branch of the render is untested. A render check for `v9.8.7-rc.1` would cover it.
