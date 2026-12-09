# Advisory review: PR #239, eight early site, release, CI and leak-fix advisory reviews

Reviewed commit: `8561f58bafbe3973c9894f837686eca47b8e413e`, "docs: advisory reviews of early site, release, CI and leak-fix PRs (8 reviews) (#239)", merged 2026-12-07.
Current tree: this branch's base, origin/main `2fa5326` (#256, #258, #259, #260 and #261 on top of `df614ee7`; none of them moved a line cited here). This doc re-checked the eight files PR #239 added against that tree. Scope: advisory only, read-only, it changes no source under review. No build was run. Line numbers in the last column are the current-tree lines the original cites resolve to at `2fa5326`.

## Summary

PR #239 lands eight standalone advisory reviews in `docs/analysis/`: one each for PRs #5, #7, #8, #9, #13, #17, #228, plus a combined review of the small site and docs set (#10, #11, #12, #14, #24, #70). They are prose only; no Swift, shell, workflow or fixture is touched by the PR, so the "never hide less than main" rule is satisfied by construction.

The eight were written against origin/main `e5a2ec19`. This spot check re-runs their `file:line` claims against `2fa5326`. Most hold exactly. The drift is in `review-PR-8.md`: 81e0e645 (#235) added three lines near the top of the `Makefile` (the `NOTARY_PROFILE` comment, its assignment and a blank line, now `:12-14`, after the `.NOTPARALLEL` block at `:8-10`), so Makefile lines `:11-41` sit 3 lower; the same commit's `sign` target (now `:45-51`) pushes lines from `:42` on 10 lower. That doc cites the reviewed commit `50d8f26f` unless it says current tree, so its `Version.swift:8` "0.5.0" is still a true statement about that commit (the same line now reads "0.7.0"); its one current-tree claim that went stale is "the same Makefile recipe at `Makefile:18-31`" (now `:21-34`). One citation in `review-PR-13.md` (the "What redaction does not promise" heading at `redaction.md:219`) still matches. No citation that this check could resolve turned out wrong on the line it names.

## What changed

PR #239 added eight files and changed nothing else (`git show --stat 8561f58b`: 8 files, 634 insertions, 0 deletions):

1. `docs/analysis/review-PR-5.md`, site i18n gate.
2. `docs/analysis/review-PR-7.md`, npm publish workflow.
3. `docs/analysis/review-PR-8.md`, v0.5.0 release, build stamp, signing/tap gates.
4. `docs/analysis/review-PR-9.md`, home page is the intro.
5. `docs/analysis/review-PR-13.md`, any-LLM home and intro, install page.
6. `docs/analysis/review-PR-17.md`, Claude review and second-review workflows.
7. `docs/analysis/review-PR-228.md`, four redaction leak fixes.
8. `docs/analysis/review-PRs-small-site-docs.md`, the six small site and docs PRs.

## Citation spot checks

Sixteen claims, drawn from all eight docs, re-checked at `2fa5326`. "still true" means the named line carries the same content; "moved" means the claim is correct but the line number shifted. `review-PR-8.md` cites its reviewed commit `50d8f26f`, not `e5a2ec19`, unless it says current tree.

| Doc | Claim checked | Cited file:line (at e5a2ec19) | Status at origin/main 2fa5326 |
| --- | --- | --- | --- |
| review-PR-13.md | hero note "any Mac made after 2019 running macOS 13 or later" | site/src/content/docs/index.mdx:24 | still true |
| review-PR-13.md | hero title "Keep your secrets safe!" | site/src/content/docs/index.mdx:6 | still true |
| review-PR-13.md | site-wide meta description still on coding-agents framing | site/astro.config.mjs:17 | still true |
| review-PR-13.md | first 4,800-token mention omits the 4.7 qualifier | site/src/content/docs/introduction.mdx:31-33 | still true |
| review-PR-17.md | both Claude workflows raised to --max-turns 40 | .github/workflows/claude-review.yml:55, claude-second-review.yml:169 | still true |
| review-PR-17.md | second-review output predicate startswith("claude") | .github/workflows/claude-second-review.yml:102, :191 | still true |
| review-PR-228.md | unjoined gate builds two rendered views | Sources/CheapshotPortable/Redaction/MarkupDecode.swift:1384-1388 | still true |
| review-PR-228.md | three Bearer tail matchers padded, basic, placeholder | Sources/CheapshotPortable/Redaction/BearerTail.swift:39, :59, :87 | still true |
| review-PR-228.md | Rule gains cueRules | Sources/CheapshotPortable/Redaction/Rule.swift:51 | still true |
| review-PR-5.md | localeStatus is existence-based completeness | site/i18n.mjs:103-113 | still true |
| review-PR-7.md | tag trigger mcp-v* and tag/version gate | .github/workflows/npm-publish.yml:8-10, :36-39 | still true |
| review-PR-8.md | make check fails a binary whose --version lacks the "+" stamp | Makefile:39-40 (at 50d8f26f) | still true of the reviewed commit; the same gate is at Makefile:42-43 today (+3), where :39-41 hold the minos / LC_BUILD_VERSION checks |
| review-PR-8.md | build stamp recipe backs up, writes, builds, restores | Makefile:18-31 (at 50d8f26f and, per the doc, e5a2ec19) | moved (+3): recipe now Makefile:21-34 (`NOTARY_PROFILE` lines added at :12-14 by 81e0e645) |
| review-PR-8.md | Version.swift sets base to "0.5.0" | Sources/CheapshotCore/Version.swift:8 (at 50d8f26f) | still true of the reviewed commit; the same line now holds the base constant at "0.7.0" |
| review-PR-9.md | landing video card "17 screen transcript" | site/src/content/docs/index.mdx:45 | still true |
| review-PRs-small-site-docs.md | custom.css splits doc width 40rem from landing 64rem | site/src/styles/custom.css:9-12, :25-29 | still true |

That is 16 data rows across all 8 source docs: 15 still true, 1 moved, 0 wrong. Rows anchored to the reviewed commit `50d8f26f` are graded against that commit; the one moved row is `review-PR-8.md`'s current-tree recipe note.

## Risks

1. **`review-PR-8.md` Makefile cites are the freshest casualties.** Makefile lines `:11-41` are 3 lower at `2fa5326` (lines from `:42` on are 10 lower, past the new `sign` target; `:1-10` did not move): the "+" gate (39-40 to 42-43), the build recipe (18-31 to 21-34), and the unchecked `:19`, `:20`, `:22`, `:22-26`, `:23-26`, `:26`, `:31` and `:39` cites with them. The doc anchors those to `50d8f26f`, so they are right for that commit, but its line-4 note that the current tree "still carries the same Makefile recipe at `Makefile:18-31`" is now off by 3, and a reader jumping into today's Makefile lands a few lines early.

2. **The set is a snapshot, not a living index.** Every doc pins its "current tree" to `e5a2ec19`. From `e5a2ec19` to `2fa5326` (#229 through #264, then #256 to #261) the CI-review files cited by `review-PR-17.md` did not move, so those stay accurate. The redaction files cited by `review-PR-228.md` did not move up to `df614ee7`, but 01c11e1 (#258) then added 52 lines to `Rule.swift` after its line 197: that doc's `Rule.swift:288`, `:310-311`, `:319` and `:328-372` are now `:340`, `:362-363`, `:371` and `:380-424`. Only `Rule.swift:51`, above the insertion, was in this sample, so the spot check passed anyway. No future doc will carry a self-updating line map. The drift rate seen here (1 of 16, from one three-line insert) is low because the cited site, redaction and CI-review files were untouched; it is not a ceiling.

3. **No coverage gaps found by this check.** Each of the eight docs cites a file that still exists at the named (or near-named) line, and none of the spot-checked claims is contradicted by the current tree.

## Follow-ups

Refresh the moved citations in `docs/analysis/review-PR-8.md` against `2fa5326`:
1. Line-4 current-tree note: the recipe is now `Makefile:21-34` (+3 from 81e0e645); either re-pin it or say commit-anchored Makefile lines are 3 lower today.
2. If the doc moves to current-tree anchors: Makefile "+" stamp gate `Makefile:39-40` to `:42-43`, every other Makefile cite in `:11-41` plus 3, and any cite from `:42` on (the `test` and `install` targets) plus 10; cites in `:1-10` (such as `:10`) stay.
3. No change needed for `Sources/CheapshotCore/Version.swift:8` "0.5.0": it describes the reviewed commit `50d8f26f`.

Refresh `docs/analysis/review-PR-228.md` against `2fa5326`: every `Rule.swift` cite from `:198` to `:481` is +52 after 01c11e1 (#258), so `:288` to `:340`, `:310-311` to `:362-363`, `:319` to `:371` and `:328-372` to `:380-424`; `Rule.swift:51` stays.

The other six docs (`review-PR-5.md`, `review-PR-7.md`, `review-PR-9.md`, `review-PR-13.md`, `review-PR-17.md`, `review-PRs-small-site-docs.md`) need no citation refresh: every spot-checked line still carries the named content at `2fa5326`.
