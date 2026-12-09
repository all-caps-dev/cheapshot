# Advisory review: PR #232, Release 0.7.0 (merge 2 of 3)

Reviewed commit: `7baf5ea3ccb897ce51543f1c6e3ad3ab69c50ebc`, "Release 0.7.0 (merge 2 of 3) (#232)", merged 2026-12-07 18:46:47 EST. Current tree: origin/main `8146e124`, which adds #240 (dated the changelog heading), #233 (bumped cheapshot-mcp and the plugin), #235, #241 and the docs-only advisory reviews #242 to #254 on top of this change. None of them touches `Version.swift`, `VersionTests.swift`, `release.yml` or `ci-changes.sh`.

Scope: advisory only, it ships nothing. This is a static read of the merged diff (`git show 7baf5ea3`); no source file was changed and no Swift build or test suite was run. Every file:line below is as it reads at `7baf5ea3`, the merged commit, unless it says otherwise. The change is 8 insertions and 4 deletions across 3 files: `CHANGELOG.md`, `Sources/CheapshotCore/Version.swift` and `Tests/CheapshotCoreTests/VersionTests.swift`.

## Summary

The commit is the second of a three-PR release train for 0.7.0, and it carries no product logic. It does four things:

1. The release number becomes 0.7.0 (`Sources/CheapshotCore/Version.swift:8`).
2. The version test pins the new literal (`Tests/CheapshotCoreTests/VersionTests.swift:9`).
3. The changelog's `## Unreleased` heading becomes `## 0.7.0 (unreleased)` (`CHANGELOG.md:5`) and a summary paragraph is added under it (`CHANGELOG.md:7-9`).
4. The Claude Code hook section heading names the plugin release that ships with 0.7.0 (`CHANGELOG.md:135`).

The version bump is consistent with the tests that stay untouched: the unstamped build must equal the base version (`Tests/CheapshotCoreTests/VersionTests.swift:12-16`), and the base must be semver (`:18-22`), which 0.7.0 is. The changelog summary's release order (mcp first, then the binary and the Homebrew formula, then the plugin, `CHANGELOG.md:9`) is consistent with the runbook, which gives each part's own steps (binary `docs/release.md:29-31`, cheapshot-mcp `:37-40`) but not the order across them; the cross order comes from CHE-328 and is written down only in the changelog. Two release-note defects are in the diff: the PR range stops at #228 while entries from #229 and #231 are in the same section (`CHANGELOG.md:9`, `:13`, `:61`), and the text names plugin 0.1.6 and cheapshot-mcp 0.1.5 while the manifests at this commit are 0.1.5 and 0.1.4 (`CHANGELOG.md:9`; `plugin/.claude-plugin/plugin.json:4`, `mcp/package.json:3`). Both are corrected by later commits, #240 and #233. Nothing here can mask less than main did, because no redaction code changes.

## What changed

1. **Base version.** `cheapshotBaseVersion` goes from `"0.6.6"` to `"0.7.0"` (`Sources/CheapshotCore/Version.swift:8`). The build stamp path is unchanged, so a `make build` still reports `0.7.0+<commit>.<date>` and plain `swift build` and `swift test` stay unstamped (`Sources/CheapshotCore/Version.swift:8-9`).
2. **Version test.** `testVersionConstant` now expects `"0.7.0"` (`Tests/CheapshotCoreTests/VersionTests.swift:9`). The other two tests in the file are unchanged and still pass on the new number (`:12-16`, `:18-22`).
3. **Changelog heading.** `## Unreleased` becomes `## 0.7.0 (unreleased)` (`CHANGELOG.md:5`), the form the release runbook's step 1 asks for before tag day (`docs/release.md:29`).
4. **Changelog summary.** A new paragraph lists the release's user-facing changes, names the companion plugin and mcp versions, and states the release order (`CHANGELOG.md:7-9`). It also says the 30 s hook is already on main as plugin 0.1.5 since #109 and #123 (`CHANGELOG.md:9`), which the manifest at this commit confirms (`plugin/.claude-plugin/plugin.json:4`).
5. **Changelog section heading.** `### Claude Code hook` becomes `### Claude Code hook (plugin 0.1.6)` (`CHANGELOG.md:135`), matching the version named in the summary (`CHANGELOG.md:9`).

No source file outside the version constant changes. No test floor, workflow or script changes.

## Risks

1. **The PR range in the release note understates what the section covers.** `CHANGELOG.md:9` says "PRs #88 to #228", but the same section holds entries added by #229 (CHE-624, CHE-625, CHE-626 at `CHANGELOG.md:13-15`) and by #231 (`CHEAPSHOT_READ_BUDGET` at `CHANGELOG.md:61`). A reader taking the range as the release's contents misses both. This is a release-note accuracy defect, not a code defect. #240 later changed the end of the range to #232, which takes in #229, #231 and #232 (merges 1 and 2 of 3). Merge 3, #233, landed after the v0.7.0 tag (which points at #240's commit `14aabec8`) and is a plugin and mcp release, so it is rightly outside the binary's range. Low to medium, docs only.
2. **The changelog names plugin 0.1.6 and cheapshot-mcp 0.1.5, but neither version is in this tree.** At `7baf5ea3` the plugin manifest says 0.1.5 (`plugin/.claude-plugin/plugin.json:4`) and the mcp package says 0.1.4 (`mcp/package.json:3`), while `CHANGELOG.md:9` says 0.7.0 "ships with" 0.1.6 and 0.1.5. The sentence is written as a forward-looking release order, and merge 3 (#233) makes the tree match, so this is a timing note rather than an error. Low.
3. **Nothing ties the git tag to `cheapshotBaseVersion`.** `VersionTests.swift:9` pins the literal, so a version bump that forgets the test fails, but a tag can still disagree with the constant: `release.yml` triggers on any `v*` tag (`.github/workflows/release.yml:11`) and compares only the tap's current version against the new tag (`.github/workflows/release.yml:144-160`), never the binary's reported version; the `make build check` step (`.github/workflows/release.yml:41`) checks only that the binary is stamped (`Makefile:39`). A tag `v0.7.1` on a tree whose base is 0.7.0 would publish a binary that reports 0.7.0. Low, and pre-existing, but this PR is the one place the constant moves.
4. **The summary states a 25 s OCR limit without the new escape hatch.** `CHANGELOG.md:9` says the OCR time limit drops to 25 s, but #231's `CHEAPSHOT_READ_BUDGET` can raise a CLI or cheapshot-mcp read back to 100 s, recorded later in the same release at `CHANGELOG.md:61`. A reader of the summary alone gets the default, not the range. Low, docs only.
5. **The heading is `(unreleased)` at merge, and nothing checks the date that replaces it.** `CHANGELOG.md:5` is correct for a pre-tag tree, and the runbook requires a one-line PR dating it on tag day (`docs/release.md:29`), which #240 did as `2026-12-08`. The runbook also notes that nothing checks the date against the tag (`docs/release.md:29`), so the step stays manual. Low.
6. **The "keep the gap short" instruction is human-only.** `CHANGELOG.md:9` warns that plugin 0.1.6 refuses cold image reads on a 0.6.6 binary until Vision is warm, so the gap between this merge and the Homebrew formula is a real user-facing window. The text says so; nothing enforces it. Low.
7. **No redaction risk.** The diff touches no redaction, OCR or hook code. Every existing test keeps the same input and expected output; the only test change is the version literal (`Tests/CheapshotCoreTests/VersionTests.swift:9`), which is not a redaction expectation.

## Test coverage

Covered by `VersionTests` (one changed line, two unchanged tests):

1. The release number is pinned to `0.7.0` (`Tests/CheapshotCoreTests/VersionTests.swift:9`), so a bump that changes only `Version.swift` and not the test, or only the test, fails.
2. The unstamped build equals the base version (`Tests/CheapshotCoreTests/VersionTests.swift:12-16`): `swift test` never stamps, so the version it sees is the bare base. This holds for any base value; it does not pin the bump.
3. The base version is semver (`Tests/CheapshotCoreTests/VersionTests.swift:18-22`), so `0.7.0` passes and a malformed bump fails.

Gaps:

1. Nothing tests or checks the changelog heading (`CHANGELOG.md:5`). No script reads the changelog's version. `scripts/ci-changes.sh:23` names `CHANGELOG.md` only to count it as code for CI routing, because `testRepoTextSweep` reads the file for secrets (`scripts/ci-changes.sh:10-11`), not for its version. A heading that says 0.7.1 while `Version.swift:8` says 0.7.0 would pass CI.
2. Nothing tests the PR range or the companion versions in the summary (`CHANGELOG.md:9`). `scripts/check-plugin.sh` checks the plugin's mcp pin against `mcp/package.json`, not against the changelog text, so the mismatch noted in Risks item 2 is invisible to CI until merge 3 lands.
3. Nothing compares the tag with `cheapshotBaseVersion` at release time (see Risks item 3), so the test covers the constant, not the release.

The builder of this doc ran no tests, and none were rerun in the review. The diff edits no existing expected output, so the redaction suites named in the repo rules are untouched by construction.

## Follow-ups

1. Fix the PR range to include #229 and #231 (`CHANGELOG.md:9`). Already done by #240, which changed the end of the range to #232.
2. Add a check in `.github/workflows/release.yml` that the tag's version equals `cheapshotBaseVersion` from `Sources/CheapshotCore/Version.swift:8`, so a mismatch fails the release instead of shipping a binary that reports another number.
3. Add a small script or test that reads `CHANGELOG.md:5` and fails when its version differs from `Sources/CheapshotCore/Version.swift:8`. This closes the heading gap in Gaps item 1.
4. Date the changelog heading on tag day (`CHANGELOG.md:5`; `docs/release.md:29`). Done by #240 as `## 0.7.0 (2026-12-08)`.
5. Optional comment fix: the example in the version file's comment still says `0.5.0` (`Sources/CheapshotCore/Version.swift:5`), which is harmless but stale now that the base is 0.7.0.

## Verdict

Sound. This is a metadata-only change: one version constant, one test literal, and release-note text. The version bump is consistent with the tests that stay green, the release order is consistent with the runbook, and no redaction or product behavior changes, so it cannot mask less than main. The defects are in the release note, not the code: the PR range omits #229 and #231 (`CHANGELOG.md:9`), and the companion versions named there are ahead of the tree until merge 3 (`plugin/.claude-plugin/plugin.json:4`, `mcp/package.json:3`). Both were corrected after the merge, by #240 and #233, and the tag-to-version check remains a follow-up.
