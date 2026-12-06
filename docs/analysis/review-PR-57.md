# Advisory review: PR #57, release notes and version for 0.6.5

Scope: reviewed commit `15673469`; current tree origin/main `6f0ac742`. Line numbers are from `15673469` unless marked "at `6f0ac742`". Each risk and gap ends with its state in the current tree (added in the Claude review).
This review changes no source or test file.

## Summary

PR #57 (`15673469`, merged 2026-11-28) folds the `Unreleased` and `0.6.1 (unreleased)` changelog sections into `## 0.6.5 (unreleased)`, adds a "do not skip step 7" note to `docs/release.md`, and updates the `OPENAI_KEY` row in `site/src/content/docs/redaction.md`. The merged commit touches only those three files; no Swift, plugin or MCP source changes.

The version claims hold at the tree. `Sources/CheapshotCore/Version.swift:8` reads `0.6.5`, and `Tests/CheapshotCoreTests/VersionTests.swift:9` pins that value, so `--version` and the tests agree with the changelog heading (`CHANGELOG.md:5`). The hook claims also hold: the hook passes `--all-rules` (`plugin/hooks/cheapshot-read.sh:505`, `:514`), the mask gate requires a plain `X.Y.Z` of at least 0.6.1 (`plugin/hooks/cheapshot-read.sh:384-400`), and MCP source passes the flag (`mcp/src/args.ts:79`, `:102`). The CI claims match `.github/workflows/ci.yml:22`, `:31-32`, `:55-88`, and `cheapshot redact` is still not a `Command` case (`Sources/CheapshotCLI/Options.swift:10-24`), so the "internal, no user-facing change" bullet is accurate.

Two document defects remain. `docs/release.md` still describes the plugin as 0.1.2 in its release-branch paragraph while the tree, and its own new note, say 0.1.3. `CHANGELOG.md:67` calls the two Cookie known limits "strict expected failures" when the tree has exactly one such failure.

TLDR: the release number, code claims and hook gates are consistent at this commit; the runbook's plugin version paragraph and one changelog sentence are wrong about the tree.

## Correctness risks

1. `docs/release.md:25` says the release branch "bumps the plugin to 0.1.2", and `docs/release.md:27` says "Merging the branch ships plugin 0.1.2 at once". At this commit both manifests read 0.1.3 (`plugin/.claude-plugin/plugin.json:4`, `.claude-plugin/marketplace.json:12`), and the new note at `docs/release.md:21` says "The plugin is still 0.1.3". The same paragraph at `docs/release.md:27` later says "Plugin 0.1.3 closes the gap", so the runbook contradicts itself eight lines apart. The paragraph narrates what the #31 branch did, so it is history told in the present tense rather than a wrong number; still, a reader following it would expect the merge to publish 0.1.2, which it did not. Low severity. Current tree: resolved; the section is now "v0.6.5 shipped 2026-11-29" (`docs/release.md:19` at `6f0ac742`) and no longer mentions 0.1.2.

2. `docs/release.md:25` attributes the 0.6.5 version and formula move to #57 and #31. The merged commit's stat lists only `CHANGELOG.md`, `docs/release.md` and `site/src/content/docs/redaction.md`; `Sources/CheapshotCore/Version.swift:8` was already 0.6.5, set by `42556db6` (#61), and `packaging/homebrew/cheapshot.rb:4` plus `scripts/check-formula.sh:8` were moved to v0.6.5 in the same #61 commit. #31 had set them to v0.6.1. `42556db6` is an ancestor of `15673469` (merged about four hours earlier), so in the merged history #61, not #57, made the move. The values are right; the attribution is wrong. Current tree: resolved; the sentence is gone from `docs/release.md` at `6f0ac742`.

3. `CHANGELOG.md:67` says "Still open, as strict expected failures: a token named in prose with no separator ..., and the two Cookie side effects listed under Redaction." The tree has one `XCTExpectFailure(strict: true)` wrapper, for the prose token (`Tests/CheapshotPortableTests/RedactionGapTests.swift:108`). `Tests/CheapshotPortableTests/CookieChainTests.swift:4-6` states "no expected failures", and the two limits named in `CHANGELOG.md:42` (`Cookie: theme=dark sid=...` with no semicolon, and the inside of a raw JSON value) have no expected-failure marker. The two side effects PR #32 noted are described at `CHANGELOG.md:42` as closed by the scanner, so calling them "still open" is wrong under either reading. Current tree: the 0.6.5 entry is unchanged (`CHANGELOG.md:233` at `6f0ac742`), and no test in `Tests/` at `6f0ac742` calls `XCTExpectFailure` any more (the prose-token case now passes, `Tests/CheapshotPortableTests/RedactionGapTests.swift:102-111` at `6f0ac742`); as a historical release note only the Cookie clause was ever wrong.

4. `CHANGELOG.md:83` (the 0.6.0 section) says `scripts/check-plugin.sh` fails when "the pin, the marketplace version and the plugin version disagree". The script compares the pin to `mcp/package.json` (`scripts/check-plugin.sh:51-55`) and the marketplace entry to `plugin.json` (`scripts/check-plugin.sh:17-18`), but never compares the plugin version to the pin. Overstated (Claude review): the plugin and cheapshot-mcp carry independent version numbers that need not match (the 0.6.1 prep at `02d7c9d6` shipped plugin 0.1.2 with cheapshot-mcp 0.1.3), so the sentence is best read as two pairwise checks, which the script does make. Its loose wording is a nit, not a defect; the real step 7 risk is a pin move without a plugin bump, which is Test gap 1.

## Test gaps

1. No check makes a pin move carry a plugin bump. `scripts/check-plugin.sh:51-55` asserts `plugin/.mcp.json` equals `mcp/package.json`, and `scripts/check-plugin.sh:17-18` asserts the two plugin manifests agree, but a PR that moves the pin to 0.1.4 and bumps `mcp/package.json` while leaving `plugin.json` at 0.1.3 passes CI. Equality of the two numbers is not the invariant (they differ legitimately); the missing check is diff-based: a change to the pin or the hook without a plugin version change. Current tree: still true (`scripts/check-plugin.sh:14-18`, `:58-60` at `6f0ac742`). That is the cached-plugin failure `docs/release.md:21` and `docs/release.md:38` describe, and only the hand step prevents it.

2. The two Cookie known limits in `CHANGELOG.md:42` are untested. `Tests/CheapshotPortableTests/CookieChainTests.swift:4-6` says the file carries no expected failures, and there is no case for a pair after a refused value with no semicolon (`Cookie: theme=dark sid=...`) or for the inside of a raw JSON cookie value. A regression in either limit, or a future fix, would not move a test. Current tree: resolved; both shapes are now pinned (`Tests/CheapshotPortableTests/CookieChainTests.swift:465` for `Cookie: theme=dark sid=...`, `:42-50` for JSON values, at `6f0ac742`).

3. The strict-expected-failure claim at `CHANGELOG.md:67` has no test behind it. Only `Tests/CheapshotPortableTests/RedactionGapTests.swift:108` is wrapped, so the sentence's second clause is not exercised by the suite; the gap is in the document, not in coverage of the behaviour.

4. Nothing checks that the changelog's top heading matches the release number. `CHANGELOG.md:5` reads `0.6.5` while `Tests/CheapshotCoreTests/VersionTests.swift:8-10` pins only `cheapshotVersion`. A future release PR could bump `Version.swift` and leave the changelog heading stale (or the reverse) with CI green. Current tree: still true; `CHANGELOG.md:5` at `6f0ac742` is `## Unreleased` and no script or test compares a release heading with `cheapshotBaseVersion`.

## Follow-ups

- Done in the current tree. Was: fix `docs/release.md:25` and `docs/release.md:27` to describe plugin 0.1.3, or rewrite the paragraph so the historical 0.1.2 window is marked as history rather than as what the merge ships.
- Done in the current tree. Was: correct the attribution at `docs/release.md:25`: #61 moved `Version.swift`, the formula and `check-formula.sh` to 0.6.5; #57 only carries the notes.
- Still open as a history fix (`CHANGELOG.md:233` at `6f0ac742`). Rewrite `CHANGELOG.md:67` to name only the prose-token gap as the strict expected failure, and list the two Cookie limits as known limits (or add expected-failure tests for them).
- Add a diff-based CI check that fails when `plugin/.mcp.json` or `plugin/hooks/` changes and `plugin/.claude-plugin/plugin.json`'s version does not, so step 7's same-PR bump is enforced rather than remembered. (An equality check between the plugin and MCP versions would be wrong; they are independent.)
- Add a cheap check that `CHANGELOG.md`'s top heading matches `cheapshotBaseVersion`, since this release PR's whole job is that alignment.
- Done in the current tree. Was optional: add `CookieChainTests` cases for the two documented limits, so the known limits are pinned as behaviour rather than prose.

## Verdict

sound with follow-ups
