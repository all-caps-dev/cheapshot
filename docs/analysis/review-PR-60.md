# Review: PR #60 (25e2a04, CHE-132): `--json` lines withhold on rebuild mismatch

Line numbers are from the current tree (2b15cbe). The `Pipeline.swift` lines cited here are
identical in 25e2a04; the `Runner.swift` lineJSON definition is also unchanged, while the
`imageEntry`/`pdfEntry` call sites moved by the later `--session` change, so those citations are
current-tree only.

## Summary

PR #60 (squash commit 25e2a04, CHE-132) changes the `--json` `lines` array so it can no longer
show text that the redacted document `text` hides. The old fallback redacted each line on its
own when a rule ate a newline, which left the second half of a two-line hit, and any hit that
needs the line above, in the array. The commit replaces that fallback with an all-lines withhold:
when the joined redaction does not split back to one text per line, every line keeps its number,
box, confidence and fence, and its text becomes `Pipeline.withheldLineText`
(`Sources/CheapshotCore/Pipeline/Pipeline.swift:100`, `:114`, `:155`). It adds a checked image
overload `redactLines(_:matching:with:)` (`Pipeline.swift:135`) and a PDF twin
`redactPages(_:matching:with:)` (`Pipeline.swift:145`), and wires them into `readImage`
(`Pipeline.swift:235`) and `readPDF` (`Pipeline.swift:265`). It adds `RedactLinesWithheldTests`
and updates the parity, runner and pipeline tests plus the docs.

The change meets its stated goal on the shipped paths. The public reads keep a page's lines only
when `Layout.text(out) == text` (`Pipeline.swift:138`) or `PDFSource.text(of: out) == text`
(`Pipeline.swift:149`), so a kept line text is a segment of the redacted `text` and cannot show a
secret that `text` hides. The shipped `--json` path emits `read.lines` and `read.document` through
`lineJSON(alreadyRedacted:)` (`Sources/CheapshotCLI/Runner.swift:637`, `:652`), and those reads are
the checked ones. The risks below are about line attribution and coverage, not about a live leak.

## Correctness risks

1. The split guard proves only that the part count matches, not that the parts line up
   (`Pipeline.swift:119-121`). A line whose own text holds a bare `\n` adds a part; a line that
   ends with a bare `\r` makes the join separator a single `\r\n` Character, which the split on
   Character `\n` does not split, so it removes a part. When the two cancel, the count matches but
   every later part is shifted. The checked overloads then compare the full rebuild
   (`Pipeline.swift:138`, `:149`), which still matches because the concatenation is unchanged, so
   the shifted texts are kept. Example: lines `["alpha\nbeta", "gamma\r", "delta"]` produce parts
   `["alpha", "beta", "gamma\r\ndelta"]`, which zip onto the three lines as `"alpha"`, `"beta"`,
   `"gamma\r\ndelta"`. No secret survives, because the concatenation is still the redacted text.
   When no fence or page marker sits next to the shifted lines, the checked overloads' full
   rebuild still matches and `lines[]` can show one line's text on another; when a shifted part
   lands on a line with a different `fenced` flag, `Layout.text` adds fence lines
   (`Sources/CheapshotPortable/OCR/Layout.swift:373-377`), the rebuild differs, and
   `Pipeline.swift:138` withholds the page instead of mislabelling it. Reachability is narrow: OCR lines normally
   hold no newline (`Sources/CheapshotCore/OCR/OCR.swift:255`, `:267`), and the PDF text lane
   splits on Character `\n` and strips trailing whitespace, a bare `\r` included
   (`Sources/CheapshotCore/PDF/PDFSource.swift:178`, `:182`), so a text-lane line as read holds
   neither half of the example; but the commit's own comment at `Pipeline.swift:108` allows a
   line to hold a newline. Redaction itself can also reach the misalignment, on the PDF text
   lane too. A text-lane line can hold an embedded `\r\n`, because the split at
   `PDFSource.swift:178` does not break inside that Character (risk 2). A custom rule that
   consumes the `\r` and stops before the `\n` (for example `[^\n]*`, since ICU `[^\n]` matches
   `\r`) leaves a bare `\n` in the redacted joined text, so the split at `Pipeline.swift:120`
   adds a part. A newline-eating rule elsewhere on the same page (the CHE-132 case) removes one,
   the count matches, and because the concatenation is unchanged `Pipeline.swift:138` and `:149`
   keep the shifted texts. None of the built-in rules do this: their `[^\n...]` prefixes
   (`Sources/CheapshotPortable/Redaction/Rule.swift:198-205`, `:277`) are followed by a space,
   tab, digit or non-whitespace capture, so no match can end between the `\r` and the `\n`. It
   is still not a leak, but a custom rule that splits a CRLF Character reaches it, which is why
   follow-up 1's index mapping, not only rejecting input lines that hold a newline, is the fix.

2. The same guard also over-withholds at a CRLF boundary. A line that ends with a bare `\r` merges
   with the join `\n` into one Character, so the split loses a part and the page is withheld even
   when no rule ate a newline (`Pipeline.swift:119-121`). This is fail-closed and not a leak, and
   the PDF text lane cannot produce such a line (`PDFSource.swift:182`). The
   existing CRLF test covers only an embedded `\r\n`
   (`Tests/CheapshotCoreTests/RedactLinesWithheldTests.swift:94-100`), which the split does keep
   (`PDFSource.swift:178` splits the same way).

3. `CLI.lineJSON(_:redactor:)` still calls the unchecked overload
   (`Sources/CheapshotCLI/Runner.swift:165-166`). It redacts with `Pipeline.redactLines(_:with:)`
   and never compares against a laid-out `text`, so a rule that only matches the layout, such as a
   rule keyed on a fence line, leaves the secret in `lines[]`. The fence unit test at
   `RedactLinesWithheldTests.swift:125-135` proves the unchecked overload alone is not enough. The
   shipped CLI does not use this helper: `imageEntry` and `pdfEntry` call
   `lineJSON(alreadyRedacted:)` on `read.lines` (`Runner.swift:637`, `:652`), and those reads are
   checked. The helper is used only by tests (`Tests/CheapshotCLITests/RunnerTests.swift:240`,
   `:261`, `:277`, `:450`, `:543`). It is a latent trap for the next caller, not a live leak.
   PR #74 later made the unchecked overload `package` (`Pipeline.swift:114`), so the trap is now
   limited to this package's own targets.

4. `redactPages` redacts each page with the unchecked overload (`Pipeline.swift:148`) and checks
   only the whole document (`Pipeline.swift:149`). A page whose split fails is withheld, which
   changes the rebuild, so the document check then withholds every page (`Pipeline.swift:150`).
   That is fail-closed, not a leak, but one page's split failure hides every page's line text.
   CHE-143 item 2 tracks narrowing this; this review only notes the interaction.

5. The withheld sentinel is a plain string. `Pipeline.withheldLineText` is `"[REDACTED]"`
   (`Pipeline.swift:100`), and `lineJSON` emits only `n`, `text`, `bbox` and `confidence`
   (`Runner.swift:156-162`). A consumer cannot tell a withheld line from a line whose real text is
   `"[REDACTED]"` or from a custom rule named REDACTED. This is not a leak, but it makes the
   fail-closed state invisible in the `--json` output.

## Test gaps

1. No public-API test asserts slot equality for the kept path.
   `Tests/CheapshotCoreTests/PipelineTests.swift:160` asserts `r.text.contains(l.text)` for each
   line, which is weaker than "line i is the i-th slot of `text`". The checked overload's keep path
   is pinned at the internal level by `RedactLinesWithheldTests.swift:137-144`, but a `readImage`
   test should assert the exact slot.

2. No test covers the CRLF boundary or the misalignment in risk 1.
   `RedactLinesWithheldTests.swift:94-100` covers an embedded `\r\n` only. No test covers a line
   that ends with a bare `\r` (the over-withholding at `Pipeline.swift:119-121`) or a line whose
   own text holds a bare `\n` next to a `\r`-terminated neighbor (the misalignment).

3. No test covers a split failure on one page of a PDF whose other pages split cleanly.
   The parity test drives the newline rule through a two-page PDF
   (`Tests/CheapshotCLITests/PipelineParityTests.swift:97`, `:280`), but that rule breaks the
   split on every page, and `RedactLinesWithheldTests.swift:146-160` (fence-keyed) and
   `:175-207` (cross-page) never fail a page split. So no test shows a clean page being withheld
   only because another page failed at `Pipeline.swift:148` and the document check at
   `:149-150` then withheld every page.

4. No test runs the unchecked CLI helper against a fence-keyed rule. `RunnerTests.swift:252-266`
   and `:536-546` use built-in and context rules; neither is a rule that only matches the laid-out
   text, so `CLI.lineJSON(_:redactor:)` (`Runner.swift:166`) is not proven safe for that case.

5. No end-to-end parity test covers a fence-keyed rule. `PipelineParityTests.swift:275-288` uses
   the newline rule with `assertSameExceptWithheldLines` (`:161-179`), so image and PDF withholding
   is proven end-to-end for an eaten newline. The fence-keyed withhold is only unit-tested
   (`RedactLinesWithheldTests.swift:125-135`, `:146-160`).

## Follow-ups

1. Make the split alignment explicit instead of count-based. Split the laid-out text
   (`Layout.textParts`, `Sources/CheapshotPortable/OCR/Layout.swift:369-378`) and map each part to
   its line index, or reject a joined text that holds a line-internal newline or a boundary CRLF
   (`Pipeline.swift:119-121`). Rejecting covers only newlines in the input lines; the index
   mapping also covers a custom rule that splits a CRLF Character during redaction (risk 1).
   This keeps the current withhold on a mismatch; it only stops the misattribution in risk 1. CHE-143 item 1's `textParts` sketch is the likely vehicle, but the
   point here is the guard's correctness, not the loosening.

2. Route `CLI.lineJSON(_:redactor:)` through the checked overload, or delete it
   (`Runner.swift:165-166`). Production already uses `lineJSON(alreadyRedacted:)`
   (`Runner.swift:637`, `:652`), so the helper can take a `text` argument or be removed with its
   tests moved onto the Pipeline reads. This closes risk 3.

3. Add a withheld flag or a distinct sentinel (`Pipeline.swift:100`, `Runner.swift:156-162`) so a
   consumer can tell a withheld line from a redacted one. An additive `"withheld": true` key would
   do, but adding a JSON key is a contract change, so decide it in its own card.

4. Add the missing tests listed under Test gaps: a public `readImage` slot-equality test, a CRLF
   boundary test, a per-page PDF split-failure test, an unchecked-helper fence test, and a
   fence-keyed parity case.

5. The over-withholding in risk 4 and the fence-keyed all-pages withhold are the CHE-143 items
   (1, 2 and 4) already written up in `docs/analysis/CHE-143-followups.md`; this review does not
   re-argue them.

## Verdict

sound with follow-ups

The merged change does what it says on both the image and PDF paths: a line is kept only when the
redacted lines rebuild the redacted `text`, and otherwise every line is withheld. No kept line can
show a secret that `text` hides, and the shipped `--json` path goes through the checked reads.
The remaining issues are a narrow misattribution in the count-only guard (risk 1), a test-only
unchecked CLI helper (risk 3), an all-pages withhold that is already tracked (risk 4), and the
missing tests. None of them blocks the merge; each is a follow-up.
