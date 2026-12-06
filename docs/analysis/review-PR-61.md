# Review: PR #61 (42556db6, CS-81): version 0.6.5 and rules v2 wording

Advisory review of merged PR #61. Scope: reviewed commit 42556db6; current tree origin/main
6f0ac742. Line numbers are from 42556db6 unless marked "at 6f0ac742". Each risk and gap ends
with its state in the current tree (added in the Claude review). No source or test file was changed by this review.

## Summary

PR #61 is a release-wording change, not a behaviour change. It sets
`cheapshotBaseVersion` to 0.6.5 (`Sources/CheapshotCore/Version.swift:8`), pins
`VersionTests` to 0.6.5 (`Tests/CheapshotCoreTests/VersionTests.swift:9`), points the formula
and its check at v0.6.5 (`packaging/homebrew/cheapshot.rb:4`, `:16`,
`scripts/check-formula.sh:8`), and changes every "0.7.0" rules v2 and `--all-rules` threshold
in `--help`, the hook, the plugin skill and cheapshot-mcp to 0.6.5
(`Sources/CheapshotCLI/Output.swift:48`, `mcp/src/args.ts:44`, `mcp/src/run.ts:14`, `:24`,
`plugin/hooks/cheapshot-read.sh:318`, `:356`, `plugin/skills/cheapshot/SKILL.md:46`,
`mcp/test/fake-bin/cheapshot:9`, `mcp/test/run.test.ts:59`,
`plugin/tests/fake-bin/cheapshot:7`, `:14`, `plugin/tests/test-hook.sh:891`). It also
rewrites the v0.6.5 section of `docs/release.md` (`docs/release.md:19-36`).

The version numbers agree with each other and with the code. Rules file v2 and `--all-rules`
are unreleased work at this commit (`CHANGELOG.md:5`, `:9-10`), so 0.6.5 is the first release
that carries them, and "(0.6.5 and later)" at `Sources/CheapshotCLI/Output.swift:48` is
accurate. The hook's mask gate is deliberately left at 0.6.1 or later
(`plugin/hooks/cheapshot-read.sh:379`), and 0.6.5 passes a numeric comparison, as
`docs/release.md:21` says. The problems are in the changelog and the runbook, which still
carry claims the tree contradicts.

## Correctness risks

1. `CHANGELOG.md:13` still says "With a binary older than 0.7.0, which rejects `--all-rules`".
   The code changed in this same commit says 0.6.5 (`mcp/src/args.ts:44`,
   `mcp/src/run.ts:14`, `plugin/hooks/cheapshot-read.sh:318`,
   `plugin/skills/cheapshot/SKILL.md:46`), and `Sources/CheapshotCLI/Output.swift:48` says the
   version 2 object is "(0.6.5 and later)". Since v2 and `--all-rules` are unreleased at this
   commit, they ship in 0.6.5, so a 0.6.5 binary does know the flag. The changelog tells a
   0.6.5 user their binary is old when it is not. The commit message says "Release notes
   follow in #57", so #57 must correct this line; until it does, the tree contradicts itself. Current tree: fixed;
   #57 (`15673469`, merged four hours later) removed the 0.7.0 wording, and no `0.7.0`
   threshold is left in `CHANGELOG.md` at 6f0ac742.

2. `docs/release.md:28` step 2 says to change `## 0.6.5 (unreleased)` in `CHANGELOG.md` to
   the release date. At 42556db6 there is no such heading: the changelog has `## Unreleased`
   (`CHANGELOG.md:5`) and `## 0.6.1 (unreleased)` (`CHANGELOG.md:33`). Step 2 is not
   executable as written until #57 adds that exact heading; if #57 adds a differently named
   heading, the step is still wrong. A transient state between two PRs merged the same evening:
   #57 added `## 0.6.5 (unreleased)` (`CHANGELOG.md:5` at `15673469`). Current tree: fixed;
   the heading is `## 0.6.5 (2026-11-29)` (`CHANGELOG.md:171` at 6f0ac742).

3. `docs/release.md:25` says "The 0.6.5 Security section in `CHANGELOG.md` carries the upgrade
   warning." At 42556db6 the upgrade warning is at `CHANGELOG.md:39`, under
   `## 0.6.1 (unreleased)` (`CHANGELOG.md:33`), not under a 0.6.5 section. Unless #57 moves or
   renames that section, a reader at the v0.6.5 tag finds the warning under a version that was
   never released. Current tree: fixed; #57 folded the 0.6.1 section into 0.6.5, and the
   warning sits under `## 0.6.5 (2026-11-29)` (`CHANGELOG.md:171-179` at 6f0ac742).

4. `docs/release.md:23` and `:25` say the release branch and the merge ship plugin 0.1.2, but
   `plugin/.claude-plugin/plugin.json:4` and `.claude-plugin/marketplace.json:12` are 0.1.3,
   bumped in #43 (git log: `24838e2d`). `docs/release.md:25` itself then says "Plugin 0.1.3
   closes the gap", so the runbook contradicts both the tree and itself. Merging main ships
   0.1.3, not 0.1.2. The paragraph narrates the #31 branch in the present tense, so this is
   stale history more than a wrong number. Current tree: fixed; the section is now
   "v0.6.5 shipped 2026-11-29" (`docs/release.md:19-26` at 6f0ac742).

5. `docs/release.md:23` attributes the 0.6.5 bump to "#57 moves it to `0.6.5`", but this commit
   (#61) is what changes `Sources/CheapshotCore/Version.swift:8`, and the commit message says
   "Release notes follow in #57." Git history for `Version.swift` shows #31 (`02d7c9d6`) then
   42556db6 (#61); #57 does not appear. The attribution is stale. Current tree: fixed; the sentence is gone from `docs/release.md`
   at 6f0ac742.

6. `CHANGELOG.md:35` says the 0.6.1 release "Ships with plugin 0.1.2 ... and cheapshot-mcp
   0.1.3 (unchanged)", while `plugin/.claude-plugin/plugin.json:4` is 0.1.3 and
   `docs/release.md:32` and steps 5 to 7 at `:34-36` say cheapshot-mcp changed in #42 and will
   bump to 0.1.4. The 0.6.1 summary is stale on the plugin version, and "unchanged" for
   cheapshot-mcp conflicts with the runbook's "changed in #42" unless it means "version
   unchanged", which the text does not say. Current tree: fixed; the 0.6.1 summary was folded
   into the 0.6.5 entry (`CHANGELOG.md:171-175` at 6f0ac742).

## Test gaps

1. No test ties `cheapshotBaseVersion` (`Sources/CheapshotCore/Version.swift:8`) to the formula
   url (`packaging/homebrew/cheapshot.rb:4`) or to `check-formula.sh`'s hard-coded grep
   (`scripts/check-formula.sh:8`). A future bump of `Version.swift` alone passes
   `check-formula.sh` while the formula still points at the previous release, so CI would not
   catch the drift. Current tree: still true in a new form; `scripts/check-formula.sh:8` at
   6f0ac742 accepts any `vX.Y.Z` url and the formula asserts `version.to_s`
   (`packaging/homebrew/cheapshot.rb:16` at 6f0ac742), so nothing ties the url to
   `Version.swift`.

2. No test covers the help text's "(0.6.5 and later)" claim (`Sources/CheapshotCLI/Output.swift:48`).
   `Tests/CheapshotCLITests/OptionsTests.swift:6-8` assert only that the parsed command is
   help; nothing reads the version sentence. A later version bump leaves that sentence stale
   silently. Current tree: still true and low; the sentence is now
   `Sources/CheapshotCLI/Output.swift:56` at 6f0ac742 and no test reads it. A historical
   "since" claim does not go stale on a bump, so this is a nit.

3. No check asserts the changelog has a heading for the current version.
   `Tests/CheapshotCoreTests/VersionTests.swift:9` pins the constant; nothing compares it to
   `CHANGELOG.md:5` or `:33`. That is how a build at this commit can report 0.6.5 while the
   changelog names no 0.6.5 entry. Current tree: still true; no script or test compares
   `cheapshotBaseVersion` with a `CHANGELOG.md` heading at 6f0ac742.

4. The mask-gate tests pin 0.6.1 and 0.6.10 (`plugin/tests/test-hook.sh:844-845`) but not
   0.6.5, the version this release ships. The comparison is numeric and generic, so this is
   low priority, but a pin at the shipping version would catch a future threshold typo. Current tree: still
   true (`plugin/tests/test-hook.sh:1397-1398` at 6f0ac742).

5. The docs site never mentions the rules v2 object form, presets, `--all-rules` or
   `--list-rules` at this commit. `site/src/content/docs/claude-code.md:118` says "0.6.0 or later" and
   `site/src/content/docs/mcp.md:153` describes only the rules lookup;
   no page states the 0.6.5 threshold that `Sources/CheapshotCLI/Output.swift:48` now carries.
   There is no check tying the site's version claims to the CLI. Current tree: fixed; the site
   documents rules v2 and the 0.6.5 threshold (`site/src/content/docs/claude-code.md:205-210`
   at 6f0ac742).

## Follow-ups

1. Done by #57. Was: correct `CHANGELOG.md:13` to 0.6.5, or have #57 do it, so the shipped changelog matches the
   code and the help text.

2. Done by #57. Was: in #57, create the `## 0.6.5 (unreleased)` heading, move the upgrade warning and the rest of
   the `## 0.6.1 (unreleased)` section under it, and confirm `docs/release.md:28` and `:25`
   then name real headings.

3. Done in the current tree. Was: update `docs/release.md:23` and `:25` to plugin 0.1.3, and rewrite the "0.1.2 window"
   paragraph to say what actually ships when main is merged: 0.1.3 already closes the gap.

4. Done in the current tree. Was: fix the "#57" attribution at `docs/release.md:23`: this commit bumps `Version.swift`; #57
   carries the release notes.

5. Done by #57 (folded into 0.6.5). Was: update the 0.6.1 summary at `CHANGELOG.md:35` to plugin 0.1.3 and to the cheapshot-mcp story
   (changed in #42, version bump to 0.1.4 at release per `docs/release.md:32` and `:34-36`), or
   fold that section into the 0.6.5 entry.

6. Still open. Add a check, script or test, that ties `Version.swift`, `packaging/homebrew/cheapshot.rb`,
   `scripts/check-formula.sh` and a `CHANGELOG.md` heading together.

7. Done in the current tree. Was: document rules v2, presets, `--all-rules` and `--list-rules` on the docs site with the 0.6.5
   threshold.

## Verdict

sound with follow-ups

The version constant, `VersionTests`, the formula, `check-formula.sh` and every 0.6.5 code
comment agree with each other, and 0.6.5 is correctly the first release that carries rules v2
and `--all-rules`. At 42556db6 the changelog still stated the 0.7.0 threshold
(`CHANGELOG.md:13`), and the runbook's date step named a heading that did not exist yet and
said plugin 0.1.2 while the tree had 0.1.3 (`docs/release.md:23`, `:25`, `:28`). The builder
called that "needs a fix". The Claude review downgraded it: #57 (`15673469`), merged the same
evening, fixed the 0.7.0 line, the heading and the 0.6.1 fold, and the runbook and site are
corrected in the current tree 6f0ac742. What stays open is a missing check tying
`Version.swift`, the formula and a changelog heading together (Test gaps 1 and 3), plus two
nits. No code or version number needs to change.
