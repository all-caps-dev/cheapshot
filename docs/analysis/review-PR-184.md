# Advisory review: PR #184, withhold `--json` lines when the raw lines do not split back (CHE-202)

Reviewed commit: `c4dd2555d12a9166ccf8e128147a8bbe458bcffc`, "Withhold --json lines when the raw lines do not split back (CHE-202) (#184)", 2026-12-04.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the squash commit `c4dd2555` and the current tree at HEAD `6f0ac742`. The reviewed function (`Sources/CheapshotCore/Pipeline/Pipeline.swift:115-132`) and the test file (`Tests/CheapshotCoreTests/RedactLinesWithheldTests.swift`) are identical between `c4dd2555` and `6f0ac742`; the only later `Pipeline.swift` edits start at line 293 (the `ReadError` and link/markup code), so citations at or below line 292 hold at both, and citations above 292 are given from the current tree. This review did not run the suite (a docs-only task, and other jobs share the Mac); it reads the code and the tests.

## Summary

PR #184 (squash `c4dd2555`) hardens `Pipeline.redactLines(_:with:)`, the overload that redacts lines joined and split back without checking against a read's laid-out `text`. The old code redacted the joined lines and withheld only when the redacted split came back with the wrong count. A line whose own text holds a standalone `\n` adds a part, and a line ending in a lone `\r` absorbs the `\n` written after it into a `\r\n` grapheme and removes a part, so the two can cancel and leave the right count with every part shifted onto the wrong line. The commit builds the raw joined text (`Pipeline.swift:120`), refuses when any line ends in CR or the raw text does not split into one part per line (`Pipeline.swift:124`), then redacts and splits as before (`Pipeline.swift:125-126`). The four new tests pin the CR cancel-out (`Tests/CheapshotCoreTests/RedactLinesWithheldTests.swift:106-114`), the no-CR eaten-newline cancel-out (`RedactLinesWithheldTests.swift:119-129`), a lone CR on a non-final line (`RedactLinesWithheldTests.swift:133-138`), and a mid-line CR that must stay (`RedactLinesWithheldTests.swift:141-145`).

On the three focus questions: the change cannot mask or redact less. When the new guard passes, the raw parts are exactly the lines in order, so the zip cannot misplace a text; when it fails, `withheld` (`Pipeline.swift:253-255`) replaces every text with `withheldLineText` (`Pipeline.swift:101`). The premise that redaction cannot add a standalone `\n` is not proved here: a plain replacement is `[NAME]` (`Sources/CheapshotPortable/Redaction/Redactor.swift:324`), and the line-keeping form preserves the 0x0A count (`Redactor.swift:352-373`), but `textLines` splits on the Character `\n` (`Pipeline.swift:229-231`), so a hit whose range ended between the `\r` and `\n` of a mid-line CRLF would leave a standalone `\n` without adding a 0x0A byte. Whether any rule can end a hit there was not checked (risk 1, gap 8). Given the premise, the second guard at `Pipeline.swift:126` catches every reduction, and a matching count means each redacted part still corresponds to its raw part. I found no fail-open path.

Reach note: in the shipping CLI the `--json` line arrays are built from `ImageRead.lines` and `PDFRead.document.pages[].lines` (`Sources/CheapshotCLI/Runner.swift:745`, `Runner.swift:763`), which come from the checked overloads (`Pipeline.swift:392`, `Pipeline.swift:173-222`), and those already had the same raw guard (`Pipeline.swift:154`). The changed overload reaches shipping reads only through `bandsShow` (`Pipeline.swift:412-430`), where a withheld page makes the guard fail and emits main's page (`Pipeline.swift:416-418`), the documented safe direction. The two-argument `lineJSON` helper that calls the changed overload (`Runner.swift:202-203`) is used only by tests (`Tests/CheapshotCLITests/RunnerTests.swift:469`, `RunnerTests.swift:490`, `RunnerTests.swift:506`, `RunnerTests.swift:779`). So the `--json` path the PR title names was already covered by the checked overloads; this commit is defense in depth plus a hardening of `bandsShow`.

## Correctness risks

1. **No reduction direction, and it is structural.** The raw guard is algebraically sufficient. Joining the lines with one `\n` between each pair gives a number of Character-`\n` parts equal to the count of standalone `\n` Characters inside the lines plus the number of separators that stay standalone; a separator after a non-final line ending in a lone `\r` is absorbed into a `\r\n` grapheme and does not split. Requiring `textLines(raw).count == lines.count` and `!endsInCR(lines)` (`Pipeline.swift:124`) forces the inside count to zero, so each line is exactly one raw part in order. When the guard fails, every text becomes `withheldLineText` (`Pipeline.swift:101`, `Pipeline.swift:253-255`), which cannot show more than the zip would. The second guard (`Pipeline.swift:126`) is still needed because redaction can remove a separator. It also rests on redaction never adding one (`Redactor.swift:324`, `Redactor.swift:352-373`), and that premise counts 0x0A bytes while the split counts Characters: a hit ending between the `\r` and `\n` of a mid-line CRLF would turn that `\n` into a standalone part, and paired with an eaten separator the redacted count would still match with parts shifted. This review did not check whether any rule can end a hit there (gap 8). So the change only widens what is hidden; no path was found where it masks or redacts less than the code before it.

2. **A final line ending in a lone CR is withheld although its CR joins nothing.** `endsInCR` (`Pipeline.swift:227`) is applied to every line at `Pipeline.swift:124`. Only a non-final line's trailing CR absorbs the separator written after it; a final line's trailing CR has no separator to absorb, so its raw split is already correct. Example: `["alpha", "gamma\r"]` gives `textLines("alpha\ngamma\r").count == 2`, and the zip would keep both, but the guard withholds all of them. The checked overload already behaves this way (`Pipeline.swift:154`), so this commit copies an existing over-withholding into the `--json` and `bandsShow` path. It is the safe direction (widen only), not a leak, but it is a behavior change and it is not pinned.

3. **The second guard is still load-bearing, but not because redaction creates a CR.** Redaction can remove a separator when a plain `[NAME]` token covers a `\n` (the eaten-newline case pinned at `RedactLinesWithheldTests.swift:119-129`), so `Pipeline.swift:126` stays. A redacted line cannot newly end in CR: `lineKeepingToken` (`Redactor.swift:361-369`) writes a `\r` after the token only where the covered text already had one before a `\n` or at the end of the range, and a covered range that ends at a line end means the raw line ended in CR, which `Pipeline.swift:124` already withheld. No risk found here.

4. **The raw guard trusts `textLines` to match the PDF splitter.** `textLines` (`Pipeline.swift:229-231`) splits on the Character `\n`, and `PDFSource.textLines` (`Sources/CheapshotCore/PDF/PDFSource.swift:207-212`) does the same, so a CRLF stays inside one line. The existing test at `RedactLinesWithheldTests.swift:95-101` pins the mid-line CRLF case. The guard's correctness depends on that equivalence; a future change to either splitter would have to keep it. This is a coupling note rather than a defect.

5. **An empty `lines` array fails the count and returns empty.** `textLines("")` returns one empty part, so `lines.count == 0` fails `Pipeline.swift:124`, and `withheld([])` is `[]` (`Pipeline.swift:253-255`). The result is unchanged and pinned at `RedactLinesWithheldTests.swift:89`. No risk.

## Test gaps

1. **Final lone CR.** `RedactLinesWithheldTests.swift:133-138` pins a CR on the first of two lines; no test covers `["alpha", "gamma\r"]`, where the CR is on the final line and joins nothing (risk 2). A test would decide whether the over-withholding is intended.

2. **A plain newline line with no cancellation under `.redact`.** `RedactLinesWithheldTests.swift:151-153` pins the `.raw` early return for a line holding `\n`, but no `.redact` test covers `["one\ntwo", "three"]`, where the raw count alone (`Pipeline.swift:124`) must withhold. Both new tests have a second effect (a CR or an eaten newline), so the plain raw-count path is unpinned.

3. **A trailing `\r\n` grapheme.** `endsInCR` (`Pipeline.swift:227`) returns false for a line whose last scalar is `\n` after `\r`, so `["alpha", "gamma\r\n"]` is kept; no test pins that.

4. **A line that is exactly `\r`.** `endsInCR` returns true and the page is withheld (`Pipeline.swift:124`); no test pins it.

5. **The CLI helper path.** The new tests are at the `Pipeline.redactLines` level. The two-argument `lineJSON` helper (`Runner.swift:202-203`) has an eaten-newline test (`Tests/CheapshotCLITests/RunnerTests.swift:501-513`) but no cancel-out test, so the path the PR title names is not pinned end to end.

6. **The bands guard with an unsplittable raw line.** `bandsShow` calls `redactLines(main, with:)` and `redactLines(banded, with:)` (`Pipeline.swift:417`); no test constructs a banded case where those raw lines do not split back, so the "emit main" branch (`Pipeline.swift:418`) is unpinned for this input class.

7. **The new tests do not always say which guard fired.** `testANewlineAndATrailingCRCannotCancelOut` (`RedactLinesWithheldTests.swift:106-114`) asserts only that the raw count passes; it does not assert the redacted count also passes, so a reader cannot tell from the test that `endsInCR` rather than the redacted-count guard is what withholds. `testANewlineAndAnEatenNewlineCannotCancelOut` (`RedactLinesWithheldTests.swift:119-129`) does assert the redacted count passes, so it does pin the raw guard. This is a clarity gap, not a hole.

8. **A hit that ends inside a mid-line CRLF.** No test redacts a line holding `\r\n` where a match ends at the `\r`, so the premise in risk 1 that redaction adds no standalone `\n` is unpinned.

## Follow-ups

1. Decide on the final-lone-CR over-withholding (risk 2): restrict `endsInCR` to non-final lines at `Pipeline.swift:124` and `Pipeline.swift:154`, or document that a final trailing CR withholds. Add the `["alpha", "gamma\r"]` test either way.

2. Add the plain-newline `.redact` test (gap 2), and the trailing-`\r\n` and lone-`\r` tests (gaps 3 and 4).

3. Add a CLI-level cancel-out test for `lineJSON` (gap 5), and a `bandsShow` test with an unsplittable raw line (gap 6).

4. Reflow the doc comment at `Pipeline.swift:105-108`: it now describes two splits and runs past the file's usual width. Say plainly that both the raw and the redacted split must give one text per line.

5. Confirm the two-argument `lineJSON` helper is still needed (`Runner.swift:202-203`), since the shipping `--json` path uses the checked overloads; either wire it into the shipping payload or mark it as a test seam.

6. Check whether any rule's hit can end between the `\r` and `\n` of a mid-line CRLF, in both the plain `replace` (`Redactor.swift:320-339`) and the UTF-16 rebuild in `apply` (`Redactor.swift:267-286`), and pin the answer with a test (gap 8).

## Verdict

sound with follow-ups.

The guard is algebraically sufficient and the change only widens withholding; I found no path that masks or redacts less than the code before this commit, and no fail-open. The follow-ups are one small behavior decision (a final lone CR is withheld although it joins nothing), tests for the untested edges, and a doc-comment reflow. None of them is a leak.
