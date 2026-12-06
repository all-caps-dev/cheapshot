# Advisory review: PR #178, Bands.merge rule 4 for a split row (CHE-223, CHE-397)

Reviewed commit: `4de2e49fbf819cc588bcaa32795227f56e1f99c7`, "Bands.merge: replace every piece of a split row, not only the first (CHE-223) (#178)", 2026-12-05 00:37 -0500. Scope: advisory only, no source or test change. The commit rewrites rule 4 of `Bands.merge` (`Sources/CheapshotPortable/OCR/Bands.swift:66-82` docs, `:87-190` code), adds merge tests (`Tests/CheapshotPortableTests/BandsTests.swift:198-364`) and one end-to-end text-path test (`Tests/CheapshotCoreTests/BandsTextPathTests.swift:22-53`), and adds a CHANGELOG line. `Bands.swift`, `BandsTests.swift` and `BandsTextPathTests.swift` are unchanged between `4de2e49f` and the current tree (`6f0ac742`), so their citations hold at both; `Masker.swift`, `OCR.swift`, `Pipeline.swift`, `Redactor.swift` and `Rule.swift` changed after `4de2e49f`, so their citations are from `6f0ac742` only. The measured cases below came from the overnight run's scratch test and were not re-run in the check of this doc; the code paths they depend on were re-read and match.

## Summary

The change groups a band's new readings with the earlier added readings they overlap, decides the group on the worst new margin against the best earlier margin (`Bands.swift:137`, `:145-149`), and adds a same-band duplicate rule (`Bands.swift:160-169`). The stated goal, replacing every piece of a row one band split, is met: `testARowSplitIntoPiecesIsReplacedWhole` (`BandsTests.swift:198`), the mirror order (`BandsTests.swift:236`) and the straddling case (`BandsTests.swift:262`) all fail on the old first-index rule and pass here.

Mask safety holds. Every reading that leaves the page is either carried verbatim by a page line or its text is written to `alternates`, by itself or by an earlier reading with the same text (`Bands.swift:151-154`, `:168`, `:173-175`), and mask paints every alternate as its own plain line (`Sources/CheapshotCore/Mask/Masker.swift:199`, through `OCR.readBands` at `Sources/CheapshotCore/OCR/OCR.swift:117-122`). I traced each exit from `fresh` and each removal from `added`: none drops a reading's text without a page line or an alternate carrying it. So `cheapshot mask` cannot paint less than main for any rule that matches within one line; a custom rule that spans lines can still miss a demoted piece, because alternates are painted as single-line plain reads (`Masker.swift:199`).

Text-output redaction is weaker than that. The guard that decides whether the banded page may be printed compares it to main's unbanded page (`Sources/CheapshotCore/Pipeline/Pipeline.swift:376-384`, `:412-430`, `:571-597`), and a row only the bands read has no main counterpart, so a line the merge drops there is not caught. The new duplicate rule (`Bands.swift:160-169`) drops a piece on the assumption that the taller box's text already carries it, but the code never checks that text. A measured case below prints a line main's banded page redacted, but only for a custom rule that spans lines and only when the tall box and the piece, read in one band, disagree on the value. That is a narrow case, but the change does redact less than main there, which is the question this review asks, so the verdict is needs a fix, with a small fix named in Follow-ups.

## Correctness risks

1. **The duplicate rule demotes a piece without checking that the tall box carries its text.** The rule at `Bands.swift:160-169` demotes a winner `i` when a same-band winner `m` covers more rows and `Set(edges[i]).isSubset(of: edges[m])` (`Bands.swift:165`). The comment says the tall line "already carries it" (`Bands.swift:157-159`), but no text comparison is made. Measured on the current tree: earlier band 0 reads a tall box `user=alice password=hunter2` over two rows and `password=hunter2`; band 1 reads a tall box `user=alice password=hunter3` and a piece `hunter2`, plus a next line `abc123`. The merge puts only `user=alice password=hunter3` and `abc123` on the page; `hunter2` goes to alternates. Main's rule 4 (`4de2e49f~1`, first-index, different-band only) keeps both the tall box and the piece, so the page is `user=alice password=hunter3`, `hunter2`, `abc123`. With a custom cross-line rule `hunter2\nabc123` (the second reading at `Sources/CheapshotPortable/Redaction/Redactor.swift:121-141`), main's page redacts to `[PAIR]` and the new page leaves `abc123` in the clear. Mask still reads `hunter2` as an alternate (`Masker.swift:199`), but as a single-line plain page, so the cross-line rule matches nothing there and mask misses it too; every single-line rule is unaffected, and the case needs the tall box and the piece to read different values from the same band's pixels (OVERSTATED as a general risk: when the tall box's text ends with the piece's text, as in `BandsTests.swift:346-364`, a `hunter2\nabc123` rule still matches the page; a tall box that holds the piece's text but not at its end would not); builtins never cross a newline (`Sources/CheapshotPortable/Redaction/Rule.swift:279-281`). The guard cannot catch it because main's unbanded page is empty for these band-only rows (`Pipeline.swift:415-416`).

2. **A fresh line on one row can remove an earlier tall box that also carries another row's text.** `theirs` is the union of every earlier line a group's fresh lines overlap by half (`Bands.swift:137`), while `onRows` gates only which earlier lines a fresh line joins through (`Bands.swift:127`). Measured: earlier band 0 reads a tall box `user=alice password=hunter2` over two rows and `password=hunter2`; band 1 reads only `password=hunter2` on the second row with a higher margin. The merge removes both earlier lines and puts only `password=hunter2` on the page, so `user=alice` is off the page (it is an alternate). Main keeps the tall box only when the row-2 line comes first in the band's line order; Vision's reading order usually puts the tall box first, so this is a narrow text-output loss, not a mask loss. No test pins it: `testAnEarlierTallBoxOverTwoRowsIsReplacedOnlyWhenBothRowsBeatIt` (`BandsTests.swift:329`) only covers fresh lines on both rows.

3. **The per-row claim in the rule 4 comment is narrower than the code.** The comment says "each row's other lines are compared only with that row's" (`Bands.swift:74-77`), but `best` at `Bands.swift:145` takes the maximum margin over all of `theirs`, including an earlier tall box that spans both rows. The comment's next sentence allows that ("an old box over two rows still joins the new lines of both", `Bands.swift:77`), so this is a wording risk, not a behavior bug. No test pins the cross-row margin interaction.

4. **No fail-open path was found.** `merge` is pure and cannot throw; every band line is either kept, alternated, or cut (`Bands.swift:99-110`), and the text guard and mask passes are unchanged. The only way the change hides less than main is the cross-line case in risk 1, in the text output and in mask alike.

## Test gaps

1. **A duplicate piece whose text the tall box does not carry.** `BandsTests.swift:346-364` tests only a tall box whose text contains the piece (`user=alice password=hunter2` with `hunter2`), so the containment assumption at `Bands.swift:165` is untested. The measured case in risk 1 would pass a test added beside `BandsTests.swift:346`.

2. **A fresh line on one row removing an earlier tall box that carries another row's text.** `Bands.swift:137`; `BandsTests.swift:329` covers fresh lines on both rows, and `BandsTests.swift:310` covers a later tall box, not this shape.

3. **Three or more bands reading one row as pieces.** The union-find chain at `Bands.swift:126-130` is exercised with one line held by three bands (`BandsTests.swift:180`) and with two-band pieces (`BandsTests.swift:198`, `:236`, `:262`), but never with pieces in three bands.

4. **The winning-branch exact-text suppression.** `Bands.swift:173-175` suppresses an alternate when a page winner carries the removed line's exact text; `BandsTests.swift:169` covers the losing branch (the fresh line's text matches the earlier line), not the winning branch.

5. **The `onRows` exact-half boundary.** `Bands.swift:214` uses `>= 0.5 * a.height`; no test uses a box whose half-height lies exactly on the other line's rows, or 49 percent against 51 percent.

6. **The end-to-end text path for the primary split-row case and the duplicate rule.** `BandsTextPathTests.swift:22` drives only the tall-box repro through `OCR.readBands`, the layout and the redactor; the split-row merge and the duplicate rule are not exercised end to end. The duplicate rule is not reached by that test at all (its tall box loses, its piece wins).

7. **The duplicate rule's non-subset case.** `Bands.swift:165` keeps a piece on the page when `edges[i]` is not a subset of `edges[m]`; no test covers a piece inside a winning tall box that overlaps an earlier line the tall box does not, so the "stays on the page" branch is unpinned.

## Follow-ups

1. **Fix the duplicate rule.** At `Bands.swift:160-169`, require the taller box's text to contain the piece's text (`fresh[m].line.text.contains(fresh[i].line.text)`, a substring check; the exact equality the suppression at `Bands.swift:173` uses would keep `hunter2` on the page beside `user=alice password=hunter2` and fail `BandsTests.swift:346-364`). Add the measured case from risk 1 next to `BandsTests.swift:346`; it fails today and passes with the containment check. The check closes the value mismatch, not every cross-line case: a tall box that holds the piece's text but not at its end still keeps a `hunter2\nabc123` rule from matching. Comparing margins is not a substitute, since it never reads the text: a disagreeing tall box with the higher margin would still demote the piece.

2. **Pin the one-row-fresh-line removal.** Add the risk 2 case beside `BandsTests.swift:329` and decide whether the tall box should stay (splitting its text) or the fresh line should not remove it; the current code removes it, and main's outcome depends on the band's line order.

3. **Add a three-band pieces test** at `BandsTests.swift:180` or beside it, so the `owner` union-find chain (`Bands.swift:126-130`) is exercised across more than two bands.

4. **Add the winning-branch exact-text test** beside `BandsTests.swift:169`.

5. **Add an `onRows` boundary test** for exactly half and just under half (`Bands.swift:214`).

6. **Add a `BandsTextPathTests` case for the split-row and duplicate scenarios**, so the text output and the guard are exercised on the primary CHE-223 shape, not only on the tall-box repro (`BandsTextPathTests.swift:22`).

7. **Add the non-subset duplicate test** for the branch that keeps the piece (`Bands.swift:165`).

## Verdict

needs a fix. Mask safety holds for every single-line rule and the split-row replacement is a real improvement. The duplicate rule at `Bands.swift:160-169` demotes a piece on a text-containment assumption it never checks, and the measured case in risk 1 prints `abc123` where main's banded page wrote `[PAIR]`, but only for a custom cross-line rule and only when one band's tall box and piece disagree on the value. The change redacts less than main in that case, so it needs a fix; the fix is small (a containment check before demotion) and the rest of the change can stand, so it is a follow-up, not a revert.
