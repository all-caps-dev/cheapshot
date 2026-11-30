# CHE-143 follow-ups: loosening the fail-closed checks

Card: CHE-143 on the task board, follow-ups from the reviews of PRs #60 and #59, plus the 2026-11-28 comment.
This file covers items 1, 2, 4, 6 and 7. None of them is implemented here on purpose: each one
trades withheld line text back, so each needs its own Fable review before it lands.

Two parts of the card are implemented in this branch, and are not analysed below:

- Item 3: the unchecked `Pipeline.redactLines(_:with:)` is no longer public. Plain `internal`
  broke `CLI.lineJSON(_:redactor:)` in the separate `CheapshotCLI` target, so it uses Swift 5.9
  `package` access instead: hidden from external importers of the `CheapshotCore` library,
  visible to the package's own targets. `CLI.lineJSON(_:redactor:)` was already internal
  (`Sources/CheapshotCLI/Runner.swift:165`).
- The "From #52" item: `PDFSource.pixelSize(_:)` now refuses (nil) an empty, non-finite or
  absurd media box against `renderCropBox`'s side cap, and `PDFSource.process` throws
  instead of trapping (`Sources/CheapshotCore/PDF/PDFSource.swift:102`). The document loop
  rethrows, so one such page fails the whole document read (see item 2), not just that page.
  It refuses rather than clamps: `render` draws at `renderScale`, so a smaller bitmap would
  crop the page. This also refuses non-conforming pages over 16,384 pt a side that main
  rasterised (oversized CAD or plotter pages, `/UserUnit`); that is a fail-closed behaviour
  change, not a loosening.
  The test is `PDFSourceTests.testPixelSizeRefusesAnAbsurdOrNonFiniteMediaBox`.

## The invariant every item must keep

Main never shows line text that the redacted document text hides. A loosening may keep a line
that main withheld, but only by taking its text from the already-redacted `text`; it may never
fall back to the original line or to per-line redaction. So the proof for every item below is
the same shape:

1. every kept line text is a whole line of the redacted `text` at the matching slot;
2. no kept line contains a raw secret that `text` replaced;
3. any slot that cannot be matched is still withheld with `Pipeline.withheldLineText`.

Tests that only assert "the secret is absent" are not enough. They must also assert that the
kept text equals the `text` slot, so a future change cannot quietly start revealing the original.

## Item 1: a custom-rule hit across an inserted fence withholds the page

**Restated.** A rule that matches text across a code-fence line that cheapshot inserts makes the
checked line overload withhold every line, although the redacted `text` still holds a safe
redacted form of each line. Take each line from the already-redacted `text`, skipping the fence,
page-marker and separator slots.

**Where it is now.**
- `Sources/CheapshotCore/Pipeline/Pipeline.swift:135` is the checked image overload. It calls the
  unchecked join-and-split at `Pipeline.swift:114`, then requires `Layout.text(out) == text`;
  otherwise `Pipeline.withheld` (`Pipeline.swift:155`) replaces every line's text.
- The fence lines are inserted by `Layout.textParts` (`Sources/CheapshotPortable/OCR/Layout.swift:329`),
  and joined by `Layout.text` (`Layout.swift:322`). A rule keyed on an inserted fence hits `text`
  but not the joined lines, so the equality fails.
- The PDF twin is `Pipeline.redactPages` (`Pipeline.swift:145`), which uses `PDFSource.text`
  (`Sources/CheapshotCore/PDF/PDFSource.swift:86`) and withholds every page on any mismatch.
- Current tests that pin the withhold:
  `RedactLinesWithheldTests.testImageLinesAreWithheldWhenARuleKeysOnAnInsertedFence`
  (`Tests/CheapshotCoreTests/RedactLinesWithheldTests.swift:125`) and
  `testPDFPageLinesAreWithheldWhenARuleKeysOnAnInsertedFence` (`:146`).

**Sketch.** Build `parts = Layout.textParts(originalLines)` for the laid-out page, including the
fence slots (`line == nil`). Split the redacted `text` on the Character `"\n"` exactly as the
unchecked overload does today. If the part count differs, keep the current all-lines withhold:
a rule ate a newline, so positions are no longer trustworthy. If the count matches, map part `k`
to `parts[k].line`; skip parts with no line index (fence slots). Assign the redacted part to that
line. The result keeps geometry and takes every line text from `text`, so it cannot show more
than `text` hides. The same helper serves the PDF per-page case (item 2), where the slots to skip
are the `--- page N ---` markers and the blank separator lines.

Why the count check is enough: redaction tokens are `[NAME]` and contain no newline, so a rule
that spans a newline removes that newline and the part count drops. A rule that only changes one
part leaves the count and the positions intact. The review should confirm that no custom rule can
emit a newline in its replacement; if one can, the count check must be replaced with an explicit
slot alignment.

**Test that must prove it never redacts less than main.** Add to
`Tests/CheapshotCoreTests/RedactLinesWithheldTests.swift`, beside the existing fence test:
`testImageLinesComeFromTheRedactedTextWhenARuleKeysOnAnInsertedFence`. Use the existing
`fenceRedactor` and the fenced hex fixture. Assert that every output line text equals the matching
part of the redacted `text` (fence slots skipped), that no line contains the raw hex, and that
geometry is unchanged. Add the negative control: a rule that eats a newline still withholds every
line (`MYCREDS` fixture), so the loosening cannot swallow the CHE-132 protection. For the PDF
twin, the same assertion against `PDFSource.text(of:)` slots, in
`testPDFPageLinesComeFromTheRedactedTextWhenARuleKeysOnAnInsertedFence`.

## Item 2: one bad PDF page withholds every page

**Restated.** A mismatch on one PDF page withholds every page. Withhold only the page that cannot
rebuild its part of the redacted text, when the page markers line up.

**Where it is now.** `Pipeline.redactPages` (`Sources/CheapshotCore/Pipeline/Pipeline.swift:145`)
redacts every page, rebuilds `PDFSource.text` (`Sources/CheapshotCore/PDF/PDFSource.swift:86`),
and on any difference calls `withheld` for every page (`Pipeline.swift:150`). Existing tests:
`RedactLinesWithheldTests.testPDFPageLinesAreWithheldWhenARuleKeysOnAnInsertedFence`
(`Tests/CheapshotCoreTests/RedactLinesWithheldTests.swift:146`),
`testPDFPageLinesAreKeptWhenTheyRebuildTheText` (`:162`), and the cross-page rule at `:175`.

**Sketch.** Split the original document's `PDFSource.text` and the redacted `text` into page
segments at the original markers (`--- page N ---`), in document order. Require the same number
of segments, in the same order, with the same separator shape; otherwise keep the current
all-pages withhold. For each page, compare its redacted page body (`Layout.text` of that page's
redacted lines) with the body of the matching `text` segment. Keep the page when they are equal;
withhold that page's lines when they are not. The page marker is not line-owned, so it is skipped
(item 4). A cross-page rule still withholds every page it touches: neither page's own redaction
can rebuild the segment that holds the collapsed cross-page token. That keeps
`testRuleAcrossAPDFPageBreakLeavesNoSecretInAnyLine` green.

The page count and marker order must come from the original document, not from `text`, because a
rule may redact a marker (item 4). "Markers line up" means the original marker positions are
recoverable in `text`; a rule that eats a marker newline falls back to all-pages withhold.

**Test that must prove it never redacts less than main.** Add
`testPDFPageThatRebuildsIsKeptWhenAnotherPageDoesNot`: page 1 plain, page 2 with a fence-keyed
hit. Assert page 1's lines equal its `text` segment, page 2's lines are all
`Pipeline.withheldLineText`, no raw secret survives, and geometry is unchanged on both pages.
Add the control where the markers do not line up (a rule that eats the marker newline), which
must still withhold every page. Keep the cross-page rule test as the third control.

## Item 4: a custom rule that matches a page marker withholds every line

**Restated.** A rule that matches `--- page N ---` makes every line of every page be withheld,
because the redacted `text` no longer rebuilds from the unchanged page markers.

**Where it is now.** `Pipeline.redactPages` (`Sources/CheapshotCore/Pipeline/Pipeline.swift:145`)
compares `PDFSource.text(of: out)` with `text`. `PDFSource.text`
(`Sources/CheapshotCore/PDF/PDFSource.swift:86`) writes the marker from `page.n`, which redaction
never changes. A rule matching the marker changes only `text`, so the comparison fails and every
line is withheld (`Pipeline.swift:150`). The image path has the same class of bug for a rule that
matches an inserted fence, which item 1 covers.

**Sketch.** Treat the marker lines and the blank separators between pages as document slots that
no rendered line owns. When rebuilding for comparison, substitute the corresponding slot from the
redacted `text` for each marker instead of rebuilding it from `page.n`; or, with item 2's
per-page split, compare page bodies only and accept a redacted marker. The marker itself has no
`RenderedLine`, so nothing is lost by not comparing its text. If a rule removes the marker
entirely (for example by eating its newline), the marker positions no longer line up and the
all-pages withhold stays.

**Test that must prove it never redacts less than main.** Add
`testRuleThatMatchesAPageMarkerDoesNotWithholdThePage` in
`Tests/CheapshotCoreTests/RedactLinesWithheldTests.swift`: a custom rule matching
`--- page 1 ---` on a two-page document with a fake secret in a body line. Assert the redacted
`text` no longer contains the original marker, the body lines are kept from `text`, no raw secret
survives, and the marker's own text is not in any line. Add a control where the rule eats the
marker newline, which must still withhold every page.

## Item 6: OCR-check the painted raster after painting, as mask does

**Restated.** The flattened-PDF painter (the future `PDFLayerBoxes` caller) must re-OCR the
painted raster after painting and add any fresh hit, exactly as `Masker.mask` does, instead of
trusting the boxes it painted.

**Where it is now.** The caller does not exist in this tree yet. The contract is written into
`PDFLayerBoxes.Result` (`Sources/CheapshotCore/PDF/PDFLayerBoxes.swift:24`, `:29`): a box comes
from font metrics, so a Type3 font with a bad FontMatrix, glyphs drawn past their metrics, or
`Tz`/`Tc` scaling can leave ink outside it. The model to copy is
`Masker.mask` (`Sources/CheapshotCore/Mask/Masker.swift:590`): it paints
(`Masker.paint`, `Masker.swift:545`), re-reads with `findBoxes` (`Masker.swift:138`), adds any box
not covered by a painted rectangle (`Masker.swift:611-621`), repaints, and throws after
`maxRounds` rather than hand back a copy that may still show a secret.

**Sketch.** In the flattened caller, after painting the page raster:
1. run the same OCR source (`Masker.findBoxes`, or an equivalent `OCRSource`) over the painted
   raster, with the text output's own lines if the caller has them;
2. drop any box already covered by a painted rectangle (`Masker.covered`);
3. add the rest to the box set and repaint from the original raster;
4. repeat up to `Masker.maxRounds`; if a fresh box remains, refuse the page (no output for it).

Because the flattened caller paints a raster, the re-read is the only check that sees ink outside
the layer's font-metric boxes. It also covers annotation text if item 7 flattens it into the
raster.

**Test that must prove it never redacts less than main.** Name it in the future caller's test
file, for example `FlattenedPDFMaskTests.testPaintedRasterIsOCRdAgainAndPaintedOrRefused`. Fixture:
a page whose visible ink extends past the text-layer selection bounds (a Type3 font with a bad
FontMatrix, or glyphs drawn outside their metrics), with a fake key in that ink. Assert that the
layer box alone would leave the key visible, that the post-paint OCR finds it, and that the final
raster either has no key when OCR'd again or the caller refuses the page. The refusal branch is
the fail-closed proof: no output is better than a page that may still show the secret.

## Item 7: annotation and form-field text never reaches the backstop

**Restated.** Text in annotations and form fields is drawn into the raster but is not in
`page.string` and not in `PDFLayerBoxes`' layer lines, so the backstop cannot see it. The caller
must flatten annotations (and form-field values) or refuse a page that has them.

**Where it is now.**
- `PDFLayerBoxes.boxes` reads `page.string` (`Sources/CheapshotCore/PDF/PDFLayerBoxes.swift:37`)
  and `selection(for:)` line selections (`PDFLayerBoxes.swift:44-57`). Neither includes annotation
  or form-field text. The limitation is documented at `PDFLayerBoxes.swift:11-13` and `:29`.
- `PDFSource.renderCropBox` draws the whole page with `page.draw(with: .cropBox, to: ctx)`
  (`Sources/CheapshotCore/PDF/PDFSource.swift:246`), which includes annotations and widget
  appearance streams. So the ink can be in the raster while the layer never sees its text.
- The backstop (`PDFLayerBoxes.flagged`, `PDFLayerBoxes.swift:63`, with the page/layer comparison
  at `:116`) compares `page.string` with the layer text; annotation text is in neither.

**Sketch.** Two acceptable callers, in order of preference:
1. Flatten: draw the page with its annotations into a new single-page PDF (or render it and
   OCR the raster), so the annotation and form-field text becomes ordinary content or pixels
   that the layer or OCR can read. Then run the normal layer boxes plus the item 6 OCR check.
2. Refuse: if flattening is not done, any page with `page.annotations` that carry text, or with
   form fields whose values are non-empty, must be refused (no output) rather than passed
   through. Refusal is fail closed; the caller never hands back a page whose annotation secret
   was never checked.

The review should decide which form-field cases count as "carries text": a widget with an
appearance stream can hold visible glyphs even when its `/V` is empty, so the safe test is the
appearance stream's drawn text, not the field value alone.

**Test that must prove it never redacts less than main.** Name it in the future caller's test
file, for example `FlattenedPDFMaskTests.testAnnotationTextIsFlattenedOrThePageIsRefused`.
Fixture: a page with a text annotation (or a form field with a visible value) holding a fake key,
where the layer lines and `page.string` do not contain it. Assert that the layer-only result has
`unplaced == 0` and no box for the key, that the caller's flatten path makes the key visible to
OCR and paints it (final raster has no key when OCR'd), or that the caller refuses the page. The
proof is that no output page still shows the annotation key.

## Dependencies and order

- Items 1, 2 and 4 share one slot-alignment helper: parts of `Layout.textParts`, page markers and
  separators, with a count/order guard that falls back to the current withhold. Land them
  together or land the helper first, so the three do not invent three different alignments.
- Item 2 should land after or with item 4, because a redacted marker is one of the slots item 2
  must skip.
- Items 6 and 7 both belong to the flattened-PDF caller that does not exist yet. They should be
  designed together: item 7 decides whether the caller flattens or refuses; item 6 is the
  post-paint check that runs when it paints.
- Every item keeps `RedactLinesWithheldTests.testRuleAcrossAPDFPageBreakLeavesNoSecretInAnyLine`
  (`Tests/CheapshotCoreTests/RedactLinesWithheldTests.swift:175`) green. It is the cross-page
  control: a rule that spans pages must still withhold every page it touches.

## What the Fable review must answer

1. For item 1: can a custom rule's replacement ever contain a newline? If yes, the part-count
   guard is not enough and the slot alignment must be explicit.
2. For item 2: what exactly counts as "page markers line up" when a rule redacts a marker but
   leaves its newline? The proposal above uses the original marker positions and falls back on
   any count or order difference.
3. For item 4: should a redacted marker be compared at all, or only skipped? Skipping is simpler
   and loses no line text; comparing the redacted marker could reject a safe page for no reason.
4. For item 6: is `Masker.maxRounds` the right bound for a PDF page, and is refusing the page the
   right end state when a fresh box remains?
5. For item 7: is refusing a page with annotations acceptable for v1, or must the caller flatten
   from the start? If refusing, which annotation subtypes count as carrying text?
