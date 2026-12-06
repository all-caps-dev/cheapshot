# Review: PR #62 (ec87c127): site docs for 0.6.5 (clipboard, rules v2, redaction fixes)

Scope: reviewed commit ec87c127 (the squash commit of PR #62); current tree origin/main 6f0ac742.
Line numbers are from ec87c127 unless marked "at 6f0ac742"; each risk and gap ends with its state
in the current tree (added in the Claude review). The PR touches only
`site/src/content/docs/claude-code.md`, `ledger.md`, `mcp.md`, `redaction.md` and `use.md`
(217 insertions), so the source and test line numbers below are read at that commit, not at the
current tree. No source or test file is changed by the PR.

## Summary

PR #62 documents the 0.6.5 feature set on the public docs site: `--clipboard` and
`--clipboard-out` with exit 3, rules file v2 with presets and switches, `--preset`, `--all-rules`,
`--list-rules`, weakened-run marks, the mask 0600 and blank-read changes, the hook's 0.6.1 mask
gate and PDF detection, the three CS-05 redaction fixes, `rules_off` on the ledger line, and
cheapshot-mcp 0.1.4 passing `--all-rules`. The version claims match the code: `Version.swift`
carries `cheapshotBaseVersion = "0.6.5"` and `Tests/CheapshotCoreTests/VersionTests.swift:9`
pins it, and `CHANGELOG.md:5` calls 0.6.5 unreleased, which is consistent with a main build that
reports 0.6.5 before the tap ships it. No date claim is contradicted: the docs carry no dates and
the 0.6.5 changelog heading has none.

The big behavioral claims match the code at ec87c127. The rules v2 parser and resolver are
`Sources/CheapshotPortable/Redaction/RuleFile.swift:75-161` and
`Sources/CheapshotPortable/Redaction/RuleSelection.swift:73-102`; the weakened-run marks are
`Sources/CheapshotCLI/Options.swift:348-371`, `Sources/CheapshotCLI/Runner.swift:184-187` and
`Sources/CheapshotPortable/Ledger/Ledger.swift:22`, `:34`. Clipboard is
`Sources/CheapshotCore/Clipboard/Clipboard.swift:68-70` and `Sources/CheapshotCLI/Runner.swift:667-849`.
Mask is `Sources/CheapshotCore/Mask/Masker.swift:583-584` and `Sources/CheapshotCLI/Runner.swift:320-340` (the private folder check) plus `:433-509` (`runMask`).
The hook passes `--all-rules` at `plugin/hooks/cheapshot-read.sh:505`, `:514` and gates mask on
0.6.1 at `:382-401`. The Cookie empty pair, the `sk-` key-word rule and the fence-crossing custom
rule are in `Sources/CheapshotPortable/Redaction/CookieChain.swift:104-115`,
`Sources/CheapshotPortable/Redaction/Rule.swift:229-248` and
`Sources/CheapshotPortable/Redaction/Redactor.swift:69-145`.

The risks below are version-attribution and wording problems in the docs, not live redaction
leaks. The PR changes no code, so ec87c127 carries its parent's code. Relative to v0.6.0, the
CS-05 fixes and `--all-rules` in the hook and cheapshot-mcp widen redaction; rules v2 presets and
switches let a user narrow it on purpose, which `--all-rules` undoes for the hook and MCP paths.

## Correctness risks

1. The docs attribute the hook's `--all-rules` to plugin 0.1.3, but the changelog puts it in
   0.1.4. `site/src/content/docs/claude-code.md:162` says "Since 0.6.5 (plugin 0.1.3) the Read
   hook passes `--all-rules` on every read", and `site/src/content/docs/redaction.md:182` says
   "The Claude Code Read hook (plugin 0.1.3) ... pass `--all-rules`". `CHANGELOG.md:7` says "The
   hook and skill changes made after plugin 0.1.3 (#42, #56, #61, #68) reach plugin users with
   plugin 0.1.4"; `CHANGELOG.md:19` puts only the mask gate in 0.1.3; `CHANGELOG.md:31` says the
   hook and mcp pass `--all-rules` and that the mcp flag arrives with 0.1.4. The commit order
   confirms it: `24838e2d` is the mask gate "(plugin 0.1.3) (#43)", `d8e13995` is the all-rules
   hook and MCP change "(#42)", and `dcb925ca` is the "plugin 0.1.4" release bump. A cached
   plugin 0.1.3 hook therefore does not pass the flag, so the docs' "never thins out what the
   agent gets through Read" (`claude-code.md:162-164`) is false for that user. The source at
   ec87c127 does pass the flag (`plugin/hooks/cheapshot-read.sh:505`, `:514`), but under the
   stale `plugin/.claude-plugin/plugin.json:4` version 0.1.3, so the tree alone cannot settle
   which release carries it; the changelog does. This is the strongest finding because a 0.1.3
   user with a version 2 rules file and a preset gets a thinner Read than the docs promise.
   Current tree: fixed for the plugin number; both pages say plugin 0.1.4 (`site/src/content/docs/claude-code.md:205`,
   `site/src/content/docs/redaction.md:194` at 6f0ac742). The "Since 0.6.5" half is still open: the plugin at the v0.6.5 tag was 0.1.3 (see review-PR-71 risk 1).

2. The docs' mcp version boundary is contradicted by the tree's own version label.
   `site/src/content/docs/mcp.md:153` and `site/src/content/docs/claude-code.md:166-167` say
   cheapshot-mcp 0.1.3 does not pass `--all-rules`. The source at ec87c127 does pass it:
   `mcp/src/args.ts:46` defines `ALL_RULES`, `:79` and `:102` put it in every read and video argv,
   and `mcp/test/args.test.ts:9`, `:110-115` assert it. Yet `mcp/package.json:3` still says
   0.1.3. The published 0.1.3 predates #42, so the docs are right for a user running
   `npx cheapshot-mcp@0.1.3`, but a reader checking the tree sees 0.1.3 passing the flag. The
   0.1.4 release bump (`dcb925ca`) fixes the label; until then the version boundary the docs
   describe is not recorded in the tree. Low severity, and a release-process gap rather than a
   wrong sentence. Current tree: fixed; `mcp/package.json:3` at 6f0ac742 is 0.1.4.

3. The mask folder refusal gives a `chmod` for only one of four cases. `site/src/content/docs/use.md:224-226`
   says mask refuses when `$TMPDIR/cheapshot-masked/` is "a symlink, not a folder, owned by
   another user, or not mode 0700. The error gives the `chmod` that fixes it." In
   `Sources/CheapshotCLI/Runner.swift:331` a symlink or regular file gives "is not a plain
   directory (a symlink or a file)" with no `chmod`; `:332` gives "belongs to another user" with
   no `chmod`; only `:334-338` gives "to fix it, run: chmod 700 ...". A symlink or a foreign
   owner is not fixed by `chmod`, so the sentence is wrong for three of the four cases. Low
   severity. Current tree: still true; the sentence is unchanged at
   `site/src/content/docs/use.md:254-256` at 6f0ac742.

4. The mask blank refusal is narrower than the docs say. `site/src/content/docs/use.md:227-230`
   says mask "exits non-zero ... unless OCR status is `ok`". `Sources/CheapshotCore/Mask/Masker.swift:583-584`
   refuses only when `screenshotLike && status != .ok && boxes.isEmpty`. A screenshot-like image
   whose checked read is `.empty` but whose confidence-0 passes paint boxes is masked and exits 0.
   `Tests/CheapshotCLITests/MaskTests.swift:543-565` proves it: a faint-text screenshot under a
   0.99 floor has a checked read with no lines (status `.empty`) but confidence-0 boxes, and the
   run exits 0 and writes the copy; `Tests/CheapshotCoreTests/MaskGateTests.swift:16-18` pins the
   same decision at the pure function. The docs should say "unless the read is ok or the
   confidence-0 passes found lines to paint". Low (softened from medium in the Claude review): the code is the safer side, since a
   painted copy is what the user wants; a reader may only expect a refusal that does not
   happen. Current tree: still true; `site/src/content/docs/use.md:257-260` at 6f0ac742 is
   unchanged, and the gate is now `(screenshotLike || retried) && status != .ok &&
   boxes.isEmpty` (`Sources/CheapshotCore/Mask/Masker.swift:757-758` at 6f0ac742).

5. The docs describe 0.6.5 as current while the changelog calls it unreleased. This is not a
   factual error, but it is a version-consistency gap. `CHANGELOG.md:5` says "0.6.5
   (unreleased)" while the live docs say "Since 0.6.5" throughout (`use.md:17`, `:21`, `:33`,
   `:190`; `redaction.md:78`, `:84`, `:104`, `:135`) and `site/src/content/docs/install.md:20-24`
   installs from the tap, which at ec87c127 serves 0.6.0. A tap user can read a "since 0.6.5"
   section and not have the feature. The docs do caution about older binaries
   (`use.md:232-236`, `redaction.md:190-194`), so this is a release-timing follow-up, not a
   contradiction to fix in the prose. Current tree: moot; 0.6.5 shipped 2026-11-29 and the
   tree is at 0.6.6.

## Test gaps

1. No test covers a regular file or a foreign-owned folder at the default mask path.
   `Tests/CheapshotCLITests/MaskTests.swift:302-323` covers a planted symlink and
   `:327-353` covers a folder with mode 0755. The branches at
   `Sources/CheapshotCLI/Runner.swift:331` ("not a plain directory") and `:332` ("belongs to
   another user") have no test. The docs claim all four refusal cases at
   `site/src/content/docs/use.md:224-225`. Current tree: partly closed; the symlink message
   "not a plain directory" is now asserted through `cheapshot allow`
   (`Tests/CheapshotCLITests/StripMetadataTests.swift:306` at 6f0ac742); a regular file and a
   foreign-owned folder are still untested.

2. No test or check ties the hook's `--all-rules` to a plugin version.
   `plugin/tests/test-hook.sh:73` asserts the source hook calls the binary with `--all-rules`,
   and `scripts/check-plugin.sh:14` checks only that `plugin.json` has a semver and `:17` checks
   marketplace and plugin versions agree. Nothing asserts "0.1.3 does not pass the flag" or
   "0.1.4 does", so risk 1 shipped without a failing check. Current tree: still true; docs version claims are
   prose with no check.

3. No test or check ties the mcp `--all-rules` to 0.1.4. `mcp/test/args.test.ts:9`, `:110-115`
   assert the source args include `--all-rules`, while `mcp/package.json:3` says 0.1.3. The
   version boundary the docs describe at `site/src/content/docs/mcp.md:153` is untested, so risk
   2 shipped. Current tree: moot; the label is now 0.1.4.

4. Not a test gap (struck in the Claude review): the behaviour is already pinned. The code tests at
   `Tests/CheapshotCoreTests/MaskGateTests.swift:16-18` and
   `Tests/CheapshotCLITests/MaskTests.swift:543-565` prove that a screenshot-like image with
   status `.empty` and confidence-0 boxes is masked and exits 0. The docs' "unless OCR status is
   `ok`" at `site/src/content/docs/use.md:229` is contradicted by those tests; that is risk 4, a
   docs wording fix, and no further test is needed.

5. Narrowed in the Neon review: the code is right to give no `chmod` hint for the symlink or
   foreign-owner refusal (`Sources/CheapshotCLI/Runner.swift:331-332`), so a test asserting one
   would fail on correct code, and risk 3 is a docs wording fix like risk 4. The real gap is that
   the actual refusal messages are not asserted:
   `Tests/CheapshotCLITests/MaskTests.swift:302-323` asserts the symlink is refused and nothing is
   written, but not the message; `:327-353` asserts the `chmod 700` hint for the mode case only.
   Current tree: the symlink message is now asserted via `allow`
   (`Tests/CheapshotCLITests/StripMetadataTests.swift:306` at 6f0ac742); the foreign-owner
   message is not.

## Follow-ups

1. Partly done in the current tree: both pages now say plugin 0.1.4, but `claude-code.md:205` at 6f0ac742 still ties it to 0.6.5 (see review-PR-71 risk 1). Was: fix the plugin version attribution. Change `site/src/content/docs/claude-code.md:162` and
   `site/src/content/docs/redaction.md:182` to say plugin 0.1.4, or "the current plugin", and
   qualify a cached 0.1.3 hook the way `CHANGELOG.md:7` and `:31` do. This closes the plugin-number half of risk 1 and
   makes the hook and mcp sentences use the same published-version convention.

2. Still open (`site/src/content/docs/use.md:257-260` at 6f0ac742). Fix the mask blank sentence at `site/src/content/docs/use.md:227-230` to match
   `Sources/CheapshotCore/Mask/Masker.swift:583-584`: mask refuses when the checked read is not
   `ok` and the confidence-0 passes paint nothing; a faint line under the floor is painted, not
   refused (`Tests/CheapshotCLITests/MaskTests.swift:543-565`). This closes risk 4.

3. Still open (`site/src/content/docs/use.md:254-256` at 6f0ac742). Fix the `chmod` sentence at `site/src/content/docs/use.md:224-226`: only the mode case prints
   a `chmod`; the symlink and foreign-owner cases name what is wrong and are fixed by removing
   the link or the folder. This closes risk 3.

4. Add the missing tests: a regular file at the default mask path (and a foreign-owned folder if
   the test runner can make one) beside `Tests/CheapshotCLITests/MaskTests.swift:302-323`; a check
   in `scripts/check-plugin.sh` tying `plugin/.claude-plugin/plugin.json:4` and
   `mcp/package.json:3` to the hook and mcp flags, so a version claim cannot drift from the
   source. (A CLI test for the faint-text mask is not needed: `MaskTests.swift:543-565` already
   asserts exit 0, a written copy and painted boxes.)

5. Moot in the current tree (0.6.5 shipped). Was release timing: `CHANGELOG.md:5` says 0.6.5 is unreleased while the docs say "Since 0.6.5"
   and `site/src/content/docs/install.md:20-24` installs from the tap. Add a one-line "0.6.5 is
   not in the tap yet" note, or release the binary with the docs, so a tap user does not look for
   a feature the installed binary does not have. This is risk 5.

6. No change needed for the JSON and ledger claims: the `rules` key shape and the `partial` value
   at `site/src/content/docs/use.md:190-193` are pinned by
   `Tests/CheapshotCLITests/RulesFlagsTests.swift:98-116`, `:237-260`, and the `rules_off`
   presence and absence at `site/src/content/docs/ledger.md:33-37` are pinned by
   `RulesFlagsTests.swift:325-327`. The clipboard JSON shape at
   `site/src/content/docs/use.md:195-196` is pinned by
   `Tests/CheapshotCLITests/ClipboardModeTests.swift:92-93`, `:115-116`, `:139`.

## Verdict

sound with follow-ups

The PR is a docs-only change and the code at ec87c127 matches its big claims: rules file v2, the
weakened-run marks, clipboard and exit 3, mask 0600 and the blank gate, the hook's 0.6.1 mask
gate and PDF detection, the three redaction fixes, and `rules_off`. The version and date claims
are consistent with `Version.swift`, `VersionTests.swift:9` and the changelog, except that the
docs call 0.6.5 current while the changelog calls it unreleased, which is a release-timing note
rather than a contradiction.

The real findings are docs-side: the hook's `--all-rules` is attributed to plugin 0.1.3 when the
changelog and commit order put it in 0.1.4 (risk 1), the mask blank refusal is described more
broadly than `Masker.refusesBlank` implements (risk 4, low), and the mask folder error is said to give
a `chmod` for cases where it does not (risk 3). The mcp 0.1.3/0.1.4 claim is right for the
published package but not checkable from the tree's stale version label (risk 2). None of these
changes what the binary redacts or masks; each is a follow-up that can land as its own docs
change. No follow-up is a merge blocker. In the current tree 6f0ac742 risks 2 and 5 are fixed or moot, risk 1 is fixed for the plugin number but still ties the flag to 0.6.5 (`claude-code.md:205`); the two `use.md` mask sentences (risks 3 and 4) are still wrong.
