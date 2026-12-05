# Review of PR #3: OCR a PDF page whose text layer is garbled or drops lines

Advisory review of squash commit `f689b5e`, merged. Nothing ships from this document; no
source or test file was changed. Read the commit with `git log -p -1 f689b5e`, the current tree
at `e6b98f94` (no file cited here changed between `973bc57e`, where the review was written, and
`e6b98f94`), the tests the commit added, and the hook path that reads PDFs. The heuristic cases
quoted as measured were run through a copy of `words`, `wordPairs` and `layerMisses` taken from
`e6b98f94`.

**Scope.** The lane decision in `PDFSource.process`, the new `layerMisses`, `words` and
`wordPairs` helpers, the `--force-ocr` flag, the tests added, and the hook path that reads PDFs.

**TLDR:** The commit fixes the two reported Latin-script failures and redaction still runs on
whichever lane a page takes. The heuristic is blind on scripts without spaces (Chinese,
Japanese, Thai), flags a good page at the four-word edge and on image-only text, and makes every
text-only PDF depend on Vision, so a Vision failure now fails a read that main completed from
the text layer.

## Summary

PR #3 adds `--force-ocr` (Options.swift:29, 253; Runner.swift:624-625; Pipeline.swift:612) and
rewrites `PDFSource.process` so every page is rendered (PDFSource.swift:124) and OCR'd
(PDFSource.swift:125) before the lane is chosen (PDFSource.swift:126-131). The layer is kept only
when it has 20 or more non-whitespace characters (PDFSource.swift:44, 126) and `layerMisses`
returns 0 (PDFSource.swift:127). `layerMisses` builds a set of adjacent word pairs from the
layer (PDFSource.swift:143), judges each OCR line with at least three pairs, which is four words
(PDFSource.swift:48, 146), and counts a line as missing when more than half its pairs are absent
(PDFSource.swift:54, 148). `words` keeps tokens with two or more letters that are at least half
letters after compatibility decomposition and lowercasing (PDFSource.swift:156-163), and
`wordPairs` makes adjacent pairs (PDFSource.swift:165-167). A page that falls back returns the
OCR already run (PDFSource.swift:131), so it is not read twice.

At `f689b5e` the lane decision was the same. The current tree adds the optional `pixelSize` guard
(PDFSource.swift:119-121) and `banded: false` on the OCR call (PDFSource.swift:125), both from
later commits; the line numbers here are current-tree lines that still hold the PR's logic.

The tests added cover the two reported cases: a garbled symbol layer falls back and is still
redacted (PDFSourceTests.swift:87-98; RunnerTests.swift:585-596), a layer that drops a line falls
back (PDFSourceTests.swift:101-106), a faithful layer stays text (PDFSourceTests.swift:109-114),
`--force-ocr` moves a vector-text page to scan (PDFSourceTests.swift:116-122;
RunnerTests.swift:598-605; OptionsTests.swift:159-163), and `layerMisses` is unit-tested
(PDFSourceTests.swift:125-136). On the focus question: after this change every page is OCR'd
(PDFSource.swift:124-125), good layer or not, so no test can show a good layer "is not
re-OCRed". What the tests prove is that a good layer's text is kept (lane `text`) for an exact
synthetic layer (PDFSourceTests.swift:109-114) and for a real vector-text page
(PDFSourceTests.swift:118).

Redaction is unchanged in kind: it runs on the chosen lane's lines, and no rule is weakened. The
change can swap a clean layer for OCR text on a page that falls back, and OCR can misread a
value so a rule no longer matches it (read, not measured). On such a page a near-copy of a
value the exact layer would have had redacted can reach the output. That is the misread risk
every scanned page already carries, now applied to pages that fall back, so it is a note rather
than a regression in the rules.

## Correctness risks

1. **Scripts without spaces are never checked (medium).** `words` splits on whitespace
   (PDFSource.swift:158), so a Chinese, Japanese or Thai line is one token; `wordPairs` returns
   an empty array for a single token (PDFSource.swift:166), and the guard skips lines with fewer
   than three pairs (PDFSource.swift:146). Every such OCR line is unjudged, `layerMisses` returns
   0, and a garbled layer with 20 or more non-whitespace characters keeps the text lane
   (measured: two Chinese OCR lines against the test's `! " % &` layer give 0 misses). Failure
   scenario: the reported `! " % &` layer on a Chinese paper, with the real words visible as
   pixels, still comes out as the garbage, exactly the bug the commit set out to fix. Korean has
   spaces between word chunks, so it is judged; Arabic, Hebrew, Cyrillic and Devanagari have
   spaces and are judged in principle, but nothing tests them.

2. **A four-word line flips the page on one OCR error (medium).** `minimumLinePairs` is 3
   (PDFSource.swift:48) and the share comparison is strict (PDFSource.swift:148), so a four-word
   line has 3 pairs and 2 missing pairs (0.667) flag it. One misread interior word costs two
   pairs, so OCR misreading word 2 or 3 of a four-word line flags the whole page; misreading word
   1 or 4 costs one pair (0.333) and does not (measured: `Revenue grcw twelve percent.` against
   the clean layer gives 1 miss, `Revenue grew twelve pcrcent.` gives 0, and the five-word
   `Revenue grew twclve percent overall` gives 0). The comment's claim that one misread word is
   absorbed (PDFSource.swift:139-141) holds at five words (2 of 4 pairs is exactly 0.5, not over
   the share) but not at four. Failure scenario: a born-digital page with a four-word list item,
   caption or table header that Vision reads with one error (a symbol, a ligature, a thin font)
   drops the exact layer and its fonts for the whole page. `testProportionalFontIsNotFenced`
   already contains a four-word line (PDFSourceTests.swift:157) and would go red on such a
   misread, so the fragility is visible, but the threshold itself is untested.

3. **Image-only text on a good page forces a fallback (medium).** The check asks only whether OCR
   lines are missing from the layer (PDFSource.swift:142-149), so text the OCR reads from an
   embedded image is treated as text the layer dropped. Failure scenario: a born-digital report
   with a chart, an embedded screenshot, a stamp or a scanned signature block whose image carries
   a four-word phrase. The layer correctly holds the page's vector text, but the image phrase is
   absent from it, more than half its pairs miss, and the page takes the scan lane, losing the
   exact text and its fonts (measured: one extra OCR line `Approved by the finance committee`
   beside a layer that holds the rest gives 1 miss). Figure labels, watermarks and signature blocks are common on
   otherwise born-digital pages.

4. **A Vision failure now fails a PDF that main could read (medium).** `process` calls
   `try OCR.recognizeLayout` before the lane decision (PDFSource.swift:125), so a Vision error, a
   spent read budget or a timeout on any page throws and the whole document read fails, even when
   the page has a good layer that main read without OCR. Failure scenario: a born-digital PDF
   read through the hook inside its 100 s PDF budget (plugin/hooks/cheapshot-read.sh:61) hits a
   Vision timeout on one page (OCR.swift:370-374; the per-request deadline and read budget from
   PR #58), the document read fails, and a PDF that main read in full now returns nothing. In
   default mode the hook then asks the user whether to send the PDF unredacted
   (plugin/hooks/cheapshot-read.sh:319-345, the ask at 343), and a Vision error that is not a
   timeout goes to `failed()`, which lets a PDF through as pixels with a hint
   (plugin/hooks/cheapshot-read.sh:460-462); strict mode denies both
   (plugin/hooks/cheapshot-read.sh:339-341, 449-451). Either way the raw file reaches the model
   or the user is asked to send it, for a file whose text layer was fine.

5. **Rendering every page can fail a text-lane page that main never rendered (low to medium).**
   Main returned the text lane before rendering, so a page with a good layer never allocated a
   bitmap. `process` now renders first (PDFSource.swift:124), and `render` allocates the full 2x
   raster (PDFSource.swift:259-271). `pixelSize` applies only the 32,768 px side cap
   (PDFSource.swift:112-113, 216); the 100 megapixel area cap (PDFSource.swift:217-220) belongs
   to `renderCropBox` and is left out here on purpose (PDFSource.swift:99-104). Failure scenario: a large-format page, 14,400 pt a side, is 28,800 px a side at 2x,
   about 3.3 GB of RGBA; a page with a good layer that main read can now throw "cannot allocate a
   bitmap" (PDFSource.swift:263) and fail the whole document, which the hook in default mode
   passes as pixels (plugin/hooks/cheapshot-read.sh:460-462). A plotter or poster page in a
   born-digital set is enough. Not measured: the allocation depends on the machine's memory.

6. **Every page pays a Vision pass, so large text PDFs can exceed the hook (low to medium).**
   The docs state about a quarter of a second per page (site/src/content/docs/pdf.md:25-26). Main
   read a born-digital page from the layer without OCR, so a 400-page PDF that main read quickly
   now spends roughly 100 s in Vision alone, at or over the hook's 100 s PDF budget
   (plugin/hooks/cheapshot-read.sh:61, 135), and the timeout path asks rather than denies
   (plugin/hooks/cheapshot-read.sh:343). There is no `--trust-layer` escape hatch;
   `--force-ocr` only pushes the other way.

7. **`--min-conf` now picks the lane (low).** The OCR that decides the lane runs with the user's
   confidence floor (PDFSource.swift:125), and OCR drops lines below that floor (OCR.swift:115,
   411). Raising `--min-conf` (Options.swift:30, 259) removes lines from the comparison, so a
   garbled layer can be kept; lowering it adds noisy lines and false positives. Failure scenario:
   a user raises `--min-conf 0.9` for screenshots in the same run and a garbled PDF page now
   stays on the text lane because the OCR lines that would have flagged it were filtered out.

8. **The check is one-directional (low).** `layerMisses` never asks whether the layer holds lines
   the OCR does not (PDFSource.swift:142-149). A layer with the correct words plus extra junk (a
   duplicated garbage run, a stray column) keeps every OCR line covered and stays on the text
   lane, and the junk is output. The reported bug was garbage in place of words; garbage added to
   good words is not caught (measured: a layer with the right line plus `zz qq xx yy ww vv` gives
   0 misses).

9. **Short and numeric lines are never judged (low).** Lines under four words are skipped
   (PDFSource.swift:146), and tokens that are not at least half letters are dropped, so numbers
   contribute nothing (PDFSource.swift:160-161). A page of forms, table cells, bullets or a title
   page whose layer drops or garbles only short lines keeps the layer. The reported "silently
   leaves lines out" bug is caught only for lines of four or more word-like tokens.

10. **Repetition and the exact half hide a dropped line (low).** Pairs are matched anywhere in the
    layer (PDFSource.swift:143), so a dropped line whose adjacent pairs all occur elsewhere
    passes; boilerplate such as "the board approved the budget" repeated on a page can cover a
    dropped copy. The share is strict (PDFSource.swift:148), so a five-word line with two of four
    pairs missing (exactly 0.5) is kept.

11. **The normalization comment overstates accent handling (nit).** The comment says an accent
    drops away (PDFSource.swift:152-155). Compatibility decomposition splits a precomposed letter
    into a base and a combining mark, but the mark is part of the same grapheme cluster, so
    `filter(\.isLetter)` keeps it and an accented token stays accented; an OCR read without the
    accent then does not match (measured: `words("café")` keeps U+0301, and the four-word
    `meet at cafe tonight` against a layer `meet at café tonight` gives 1 miss). Both sides are normalized alike, so this is a comment and
    untested-edge issue, not a defect. The ligature case is tested (PDFSourceTests.swift:135);
    accents are not.

## Test gaps

1. No threshold-edge test. `testLayerMissesCountsOnlyLinesTheLayerLacks`
   (PDFSourceTests.swift:125-136) uses seven-word lines and short lines; there is no four-word
   line, no exactly-0.5 share and no single-interior-misread case. `testProportionalFontIsNotFenced`
   (PDFSourceTests.swift:156-161) does assert the text lane (159) on a page with a four-word
   line, so it would go red if Vision misread an interior word there, but it pins only the clean
   read, not the threshold.

2. No non-Latin fixture. Nothing in PDFSourceTests.swift:87-136 is Chinese, Japanese or Thai, so
   the no-pair path (PDFSource.swift:146, 166) is never exercised with a script that has no
   spaces.

3. No good layer with image-only text. `testFaithfulTextLayerStaysOnTheTextLane`
   (PDFSourceTests.swift:109-114) draws the visible words from the same strings as the layer
   (PDFSourceTests.swift:59-75), so OCR and layer cannot disagree except through OCR error; no
   embedded image or stamp is present.

4. No OCR-empty case. Nothing tests a garbled layer on a page where Vision returns no lines, or
   where `--min-conf` filters them all; `layerMisses` then returns 0 (PDFSource.swift:142-150)
   and the layer is kept.

5. No test that a Vision error or a render allocation failure fails a document with a good layer
   (PDFSource.swift:124-125). The fixtures are small and Vision succeeds.

6. No reverse-direction test: a layer with correct words plus extra junk stays on the text lane
   (risk 8).

7. No test of a layer that drops only short or numeric lines (risk 9), and no repetition case
   (risk 10).

8. No hyphenation or accent test across the layer and OCR normalization; only the "fi" ligature
   is covered (PDFSourceTests.swift:135).

9. No test that `--min-conf` changes the lane. Every PDF test uses 0.3 (PDFSourceTests.swift:93,
   103, 111, 118-120; RunnerTests.swift:586).

10. The question "is a good text layer re-OCRed": every page is OCR'd now
    (PDFSource.swift:125), so the tests can only show the layer's text is kept. They do, for an
    exact synthetic layer (PDFSourceTests.swift:109-114) and a real vector-text page
    (PDFSourceTests.swift:118), but no test covers a good real-world layer with image content, OCR noise at four words,
    accents or hyphenation, so the false-positive side is only partly proven.

## Follow-ups

1. Raise `minimumLinePairs` to 4 (five words) or add an absolute rule (at least two missing
   pairs), so a single interior misread is absorbed; add the four-word and exactly-0.5 tests.
   Addresses risk 2 and test gap 1.

2. Add a character-level or n-gram comparison when an OCR line yields fewer than
   `minimumLinePairs` pairs, so Chinese, Japanese and Thai pages are checked; add a CJK fixture.
   Addresses risk 1 and test gap 2.

3. Decide the image-only-content case explicitly: judge only OCR lines that overlap the layer's
   selection bounds, require a run of missing lines rather than one, or document that any
   four-word image text sends the page to scan. Addresses risk 3 and test gap 3.

4. Catch OCR failure and render allocation failure in `process` and keep the text lane when the
   layer has 20 or more non-whitespace characters, so a text-only PDF stays readable when Vision
   or the raster fails. Addresses risks 4 and 5, and test gap 5.

5. Add a `--trust-layer` (or `--no-ocr`) flag, or a page-count guard, so a large born-digital PDF
   does not pay a Vision pass per page inside the hook's 100 s budget. Addresses risk 6.

6. Run the lane-check OCR at a fixed floor (the default 0.3) and apply `--min-conf` only to the
   output lines, so the flag no longer changes the lane. Addresses risk 7 and test gap 9.

7. Consider the reverse direction and short lines; at minimum document that only OCR lines of
   four or more word-like tokens are checked, and that numbers are ignored. Addresses risks 8 and
   9.

8. Fix the normalization comment and add accent and hyphenation tests. Addresses risk 11 and
   test gap 8.

## Verdict

sound with follow-ups

The commit fixes both reported Latin-script failures and keeps redaction running on whichever
lane a page takes; no redaction rule is weakened, so it is safe to keep as merged. The
gaps that matter are the non-Latin no-space blind spot (risk 1), the four-word false positive
(risk 2), image-only text forcing a fallback (risk 3), and the new hard dependency on Vision and
the raster for every PDF (risks 4 and 5), which turns a Vision failure into a failed read where
main completed. None requires a revert; the first two should be fixed before the heuristic is
relied on for mixed-script document sets.
