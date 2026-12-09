# Site PDF page against the code (CHE-750)

Read-only docs check built at df614ee7; every file:line is anchored at 2fa5326, the branch base (no cite in this report moved between the two trees). Compared `site/src/content/docs/pdf.md` (85 lines) with `Sources/CheapshotCore/PDF/PDFSource.swift` (303 lines), `Sources/CheapshotCore/Pipeline/Pipeline.swift` (871 lines), the `--pages` and `--force-ocr` flags in `Sources/CheapshotCLI/Options.swift`, the usage text for both in `Sources/CheapshotCLI/Output.swift`, the per-page JSON in `Sources/CheapshotCLI/Runner.swift` (Output.swift carries the usage text only; `pdfEntry` and `lineJSON` build the payload) and the timing and retry figures in `Sources/CheapshotCore/OCR/OCR.swift`. No source, test or doc file was changed; this file is the only output. The page itself was not edited.

## Summary

The page's user contract holds. The two-lane choice, the 20-character floor, the word-pair share, the one-missing-line rule, the `--- page N ---` marker, the `source` and `pages` keys, the per-page and per-line key lists, the two coordinate spaces, the password-protected failure and the `mode: "pdf"` ledger line all match the code (22 claims checked, listed under Matches).

The 10 mismatches are all low severity and fall in two groups. Four are statements the code does not back as written: the layer check costs more than the one Vision pass the page names, because the checked read always adds a fast probe and may add a second layout pass (OCR.swift:286-302, OCR.swift:308-315); the quarter-second figure is the low end of the layout pass alone; a PDF page is read unbanded (PDFSource.swift:81-83) where a screenshot is read banded with a possible extra unbanded pass (Pipeline.swift:373, Pipeline.swift:381-390), so "the same path as a screenshot" holds only for the shared checked read; and the pair floor counts word-like tokens, not words. Six are omissions, terms the code adds and the page leaves out: `source` changes shape under `--clipboard`; `--pages` carries three extra rules; a JSON bbox is four Ints with a `[0, 0, 0, 0]` fallback; five more failure paths are fail-closed like the password one; the fence check has a stated safe direction; and the text lane's `confidence` is a constant. The page's claim that "Most born-digital PDFs are entirely this lane" (pdf.md:18) is an empirical note with no figure in the code, so it is neither confirmed nor contradicted here.

Review pass (Claude, 2026-12-09): page length corrected to 85 lines; Match 5's cite fixed (line 56 is the 20-character floor, not the pair rules) and Match 7's test cite narrowed to the lines that pin it; Matches count fixed to 22; former Mismatch 11 (per-page keys) dropped, since the page's key list is exact (see the note under Matches); Mismatch 1 softened (at least two Vision requests, not "two or three"); Mismatch 8 recounted and labelled an omission; omissions labelled as such; Follow-ups renumbered to one per remaining mismatch.

## Matches

1. **Two lanes, chosen per page** (pdf.md:12). The `PDFLane` enum has exactly `text` and `scan`, and `process` picks one per page. Cite: site/src/content/docs/pdf.md:12; Sources/CheapshotCore/PDF/PDFSource.swift:12, PDFSource.swift:141-163.

2. **Text lane reads the layer through PDFKit** (pdf.md:16). `page.string` is the layer, and `textLines` builds one `RenderedLine` per non-blank layer line with PDFKit's selection bounds. Cite: site/src/content/docs/pdf.md:16; Sources/CheapshotCore/PDF/PDFSource.swift:148, PDFSource.swift:160, PDFSource.swift:207-231.

3. **Fixed-pitch runs fenced from the font, no measurement** (pdf.md:16-17). `fenced` comes from the first glyph's font attribute through `isFixedPitch` (NSFont on macOS, UIFont elsewhere). Cite: site/src/content/docs/pdf.md:16-17; Sources/CheapshotCore/PDF/PDFSource.swift:224-228, PDFSource.swift:235-243.

4. **The layer is judged after a 2x render and a Vision read** (pdf.md:20). `renderScale` is 2, and `process` renders and runs the checked OCR before the lane test. Cite: site/src/content/docs/pdf.md:20; Sources/CheapshotCore/PDF/PDFSource.swift:57, PDFSource.swift:149-156.

5. **More than half of a line's word pairs missing** (pdf.md:21-22). `missingLineShare` is 0.5 with a strict `>` test, and a line is judged only at 3 pairs or more, which is four word-like tokens (not four words; see Mismatch 4). Cite: site/src/content/docs/pdf.md:21-22; Sources/CheapshotCore/PDF/PDFSource.swift:58-66, PDFSource.swift:175-179.

6. **One missing line rejects the layer** (pdf.md:22-23). The text lane needs `layerMisses(...) == 0`. Cite: site/src/content/docs/pdf.md:22-23; Sources/CheapshotCore/PDF/PDFSource.swift:156-157.

7. **Both real-paper failure shapes are caught** (pdf.md:23-25). A layer of `! " % &` yields no word-like token, so every judged line is missing; a layer that drops lines fails the pair share. Pinned at Tests/CheapshotCoreTests/PDFSourceTests.swift:131-132 (a dropped line is one miss; a symbol layer misses every judged line). Cite: site/src/content/docs/pdf.md:23-25; Sources/CheapshotCore/PDF/PDFSource.swift:42-46, PDFSource.swift:186-193.

8. **Scan lane under 20 non-whitespace characters** (pdf.md:30-31). The text lane needs the non-whitespace count at 20 or more, so fewer than 20 is the scan lane. Cite: site/src/content/docs/pdf.md:30-31; Sources/CheapshotCore/PDF/PDFSource.swift:56, PDFSource.swift:156.

9. **Scan lane on a rejected layer or under `--force-ocr`** (pdf.md:31-32). Both are in the one lane test, and `forceOCR` sends every page to the scan lane. The usage text says the same. Cite: site/src/content/docs/pdf.md:9, site/src/content/docs/pdf.md:31-32; Sources/CheapshotCore/PDF/PDFSource.swift:73, PDFSource.swift:156; Sources/CheapshotCLI/Output.swift:68.

10. **The lane is recorded per page** (pdf.md:33-34). Every page object in the JSON carries `lane`. Cite: site/src/content/docs/pdf.md:33-34; Sources/CheapshotCLI/Runner.swift:768-770.

11. **`--pages <N|N-M>`, default every page** (pdf.md:38-39). `parsePages` takes `N` or `N-M` with `N >= 1` and `M >= N`, and a nil range reads `1...count`. Cite: site/src/content/docs/pdf.md:38-39; Sources/CheapshotCLI/Options.swift:65-72, Options.swift:280; Sources/CheapshotCore/PDF/PDFSource.swift:95.

12. **Plain output marker line and a blank line between pages** (pdf.md:39-48). `PDFSource.text` writes `--- page N ---` per page and joins pages with a blank line, which is the example's shape. Cite: site/src/content/docs/pdf.md:39-48; Sources/CheapshotCore/PDF/PDFSource.swift:110-112.

13. **`--json` adds `source` and `pages` for a PDF** (pdf.md:52). A PDF entry gains those two keys over an image entry, which carries a top-level `lines` and no `source`. Cite: site/src/content/docs/pdf.md:52; Sources/CheapshotCLI/Runner.swift:693, Runner.swift:765-771, Runner.swift:749-752.

14. **`source` carries path, page count and `sha256`, and the hash pins the bytes** (pdf.md:52-54). `path`, `pages` and `sha256` are the three fields, and the hash is SHA-256 over the whole file data. Cite: site/src/content/docs/pdf.md:52-54; Sources/CheapshotCLI/Runner.swift:693; Sources/CheapshotCore/PDF/PDFSource.swift:68-71, PDFSource.swift:106.

15. **Page object keys `n`, `lane`, `width`, `height`, `lines`** (pdf.md:55-58). Exactly these five, and `n` is the 1-based page number from the document loop. Cite: site/src/content/docs/pdf.md:55-58; Sources/CheapshotCLI/Runner.swift:768-770; Sources/CheapshotCore/PDF/PDFSource.swift:100-106.

16. **`width` and `height` are the rendered pixels at 2x after rotation** (pdf.md:58). `pixelSize` swaps the axes on a quarter turn and scales the media box by `renderScale`, and that pair is what the entry prints. Cite: site/src/content/docs/pdf.md:58; Sources/CheapshotCore/PDF/PDFSource.swift:129-139, PDFSource.swift:154; Sources/CheapshotCLI/Runner.swift:769.

17. **Line object keys `n`, `text`, `bbox`, `confidence`** (pdf.md:59). `lineJSON` prints those four and nothing else. Cite: site/src/content/docs/pdf.md:59; Sources/CheapshotCLI/Runner.swift:167-173.

18. **Text-lane boxes are PDF points in the unrotated space** (pdf.md:66-67). They come from `page.selection(for:).bounds(for:)` in media-box points, flipped to a top-left origin, and `bounds(for:)` reports the media box as written, ignoring `/Rotate`. Cite: site/src/content/docs/pdf.md:66-67; Sources/CheapshotCore/PDF/PDFSource.swift:220-223, PDFSource.swift:114-117.

19. **Scan-lane boxes are pixels of the rendered image** (pdf.md:67-68). The scan lane returns the checked OCR's lines on the 2x bitmap, and `lineJSON`'s doc states pixels for a rendered page, points for the text lane. Cite: site/src/content/docs/pdf.md:67-68; Sources/CheapshotCore/PDF/PDFSource.swift:152-155; Sources/CheapshotCLI/Runner.swift:162-166.

20. **On a rotated page the two spaces differ, so read the lane** (pdf.md:70-72). `width`/`height` are post-rotation pixels while the text-lane box is in the unrotated media-box points; the two come from different calls. Cite: site/src/content/docs/pdf.md:70-72; Sources/CheapshotCore/PDF/PDFSource.swift:129-139, PDFSource.swift:156-160.

21. **A locked PDF: error, no partial read, `"error"` in JSON, exit 1** (pdf.md:76-78). `isLocked` throws before any page is read, the file lane appends an `"error"` entry, and a run with a failure exits 1. Cite: site/src/content/docs/pdf.md:76-78; Sources/CheapshotCore/PDF/PDFSource.swift:88-94, PDFSource.swift:106; Sources/CheapshotCLI/Runner.swift:681-686, Runner.swift:744.

22. **Ledger `mode: "pdf"`, and the figure is an estimate** (pdf.md:82-85). `ledgerEntries` writes a `pdf` line before the `image` line, `imageTokens` is the sum of each page's 2x pixel cost, and `PDFRead.imageTokens` is documented as an estimate, not a measurement. Cite: site/src/content/docs/pdf.md:82-85; Sources/CheapshotCore/Pipeline/Pipeline.swift:609, Pipeline.swift:624, Pipeline.swift:848-855.

Checked, does not hold as a mismatch: the per-page key list (pdf.md:55-59) is exactly what the JSON prints. `PDFPageResult` also holds `ocrStatus`, `retried` and `thin` (PDFSource.swift:20-29), and the CLI's PDF payload leaves them out on purpose (Pipeline.swift:616-619; Runner.swift:768-770), so the page describes the output correctly. Cite: site/src/content/docs/pdf.md:55-59.

## Mismatches

1. **"It costs one OCR pass per page" (pdf.md:25-26).** The checked read adds a fast probe request after the first pass on every page, and a probe that returns nil is run once more; a second layout pass follows when the first pass is empty and cold (or empty on a screenshot-like image), cold and well short of the probe on a screenshot-like image, or thin against the probe (Sources/CheapshotCore/OCR/OCR.swift:356, OCR.swift:364-366). So one page costs at least two Vision requests (the layout pass and the probe), and more when the probe is re-run or the read is retried; `retried` records the retry, but the PDF JSON does not print it. Cite: site/src/content/docs/pdf.md:25-26; Sources/CheapshotCore/OCR/OCR.swift:286-302, OCR.swift:308-315; Sources/CheapshotCore/PDF/PDFSource.swift:26-27, PDFSource.swift:48-49.

2. **"about a quarter of a second on Apple silicon" (pdf.md:25-26).** The code's own figures are 0.2 to 0.6 s for a warm layout pass on a 1500x2000 image and 0.1 to 0.7 s for the probe, so a warm page is 0.3 to 1.3 s, and a cold start is 25 to 41 s. The page's number is the layout pass's low end only, and no code line gives a quarter second. Cite: site/src/content/docs/pdf.md:25-26; Sources/CheapshotCore/OCR/OCR.swift:250, OCR.swift:286, OCR.swift:29-30.

3. **"the same path as a screenshot" (pdf.md:32-33).** Both use the checked read, `OCR.recognizeLayoutChecked`, but a PDF page is read unbanded (`banded: false`) and an image is read banded (`banded: true`). A 2x render of an ordinary page is taller than `Bands.height` (512 px), so the difference applies, and the image path can add a second, unbanded main read for the CHE-133 band guard, which the PDF path never runs. (PDFSource's own doc comment at PDFSource.swift:40 repeats the page's wording.) Cite: site/src/content/docs/pdf.md:32-33; Sources/CheapshotCore/PDF/PDFSource.swift:79-83; Sources/CheapshotCore/Pipeline/Pipeline.swift:373, Pipeline.swift:381-390; Sources/CheapshotPortable/OCR/Bands.swift:18.

4. **"An OCR line of four or more words" (pdf.md:21-22).** The floor is 3 pairs of word-like tokens, and a token is word-like only with 2 or more letters and letters at least half of it, after compatibility decomposition and lowercasing. A four-word line of digits, bare symbols or single letters is never judged, so the count is of word-like tokens, not words. Cite: site/src/content/docs/pdf.md:21-22; Sources/CheapshotCore/PDF/PDFSource.swift:58-60, PDFSource.swift:183-194.

5. **Omission: "`source` carries the file path, the page count, and `sha256`" (pdf.md:52-54).** That is the file lane only. Under `--clipboard` the same key holds the string `file_url`, and the hash and page count move to a `document` key with no path. The page states the object shape with no lane named. Cite: site/src/content/docs/pdf.md:52-54; Sources/CheapshotCLI/Runner.swift:693, Runner.swift:865-866.

6. **Omission: "`--pages <N|N-M>` limits the run to one page or a range. The default is every page." (pdf.md:38-39).** Three terms the code adds are missing: a range outside `1...pageCount` fails the whole document read, `--pages` with a non-PDF input is a usage error that exits 2, and `--pages` cannot be combined with `--clipboard`. Cite: site/src/content/docs/pdf.md:38-39; Sources/CheapshotCore/PDF/PDFSource.swift:95-98; Sources/CheapshotCLI/Runner.swift:648-651; Sources/CheapshotCLI/Options.swift:346.

7. **Omission: "A line's `bbox` is `[minX, minY, maxX, maxY]`" (pdf.md:63).** Each edge is written as an Int, and a box whose rounded edges are not all representable (a NaN, an infinity, a value past the Int range) comes back as `[0, 0, 0, 0]`, so a zero box is not always a placed line. Cite: site/src/content/docs/pdf.md:63; Sources/CheapshotCLI/Runner.swift:183-194.

8. **Omission: the Errors section names only the password case (pdf.md:76-78).** The page does not claim it is the only error, but five other paths fail the whole document the same way, with no partial read: a file PDFKit cannot open, a document with no pages, a page PDFKit cannot hand back, a media box with no usable raster size, and a bitmap that cannot be allocated or rendered. Cite: site/src/content/docs/pdf.md:76-78; Sources/CheapshotCore/PDF/PDFSource.swift:88, PDFSource.swift:94, PDFSource.swift:101-103, PDFSource.swift:144-146, PDFSource.swift:291-300.

9. **Omission: "fixed-pitch runs are detected and fenced" (pdf.md:16-17) is stated unconditionally.** When PDFKit's attributed string does not agree with `page.string` in length, no line on that page is fenced, which the code calls the safe direction, so a plain run of monospaced text can come out unfenced. Cite: site/src/content/docs/pdf.md:16-17; Sources/CheapshotCore/PDF/PDFSource.swift:203-206, PDFSource.swift:211, PDFSource.swift:224-227.

10. **Omission: "`lines`, one object per line with `n`, `text`, `bbox` and `confidence`" (pdf.md:59) reads as one field with one meaning.** In the text lane `confidence` is the constant 1.0 for every line, so there it marks the lane rather than a score; only the scan lane carries Vision's number. Cite: site/src/content/docs/pdf.md:59; Sources/CheapshotCore/PDF/PDFSource.swift:228.

## Follow-ups

1. Text-lane section: say the layer check runs a layout pass, then a fast probe on every page, and a second layout pass when the first is empty and cold, short and cold on a screenshot-like image, or thin (OCR.swift:356, 364-366), so a page costs at least two Vision requests rather than one.
2. Text-lane section: restate the timings from the code, 0.2 to 0.6 s for the layout pass plus 0.1 to 0.7 s for the probe warm, and 25 to 41 s on a cold start.
3. Scan-lane section: keep "the Vision OCR the check already ran", and add that the PDF read is unbanded while a screenshot read is banded and can add one unbanded pass of its own.
4. Layer-check paragraph: say the line is judged on 3 or more pairs of word-like tokens, with a token needing 2 or more letters and letters at least half of it, so a numeric or symbol line is skipped.
5. JSON section: name the lane each `source` shape belongs to: an object with `path`, `pages` and `sha256` for a file read, and the string `file_url` plus a `document` object for `--clipboard`.
6. Page ranges section: add the three terms: an out-of-range value fails the whole document, a non-PDF input with `--pages` is a usage error at exit 2, and `--clipboard` takes no `--pages`.
7. Coordinate-spaces section: say the four edges are Ints, and that a non-finite or out-of-range box is written as `[0, 0, 0, 0]`.
8. Errors section: list the other fail-closed reads beside the password one, each failing the whole document: a file PDFKit cannot open, a document with no pages, a page PDFKit cannot return, a media box with no usable raster size, and a bitmap that cannot be allocated or rendered.
9. Text-lane paragraph: add the safe direction, that a page whose attributed string disagrees with `page.string` in length comes out with no fenced line.
10. JSON bullet for `lines`: mark the text lane's `confidence` as a constant 1.0, so only the scan lane's number is a score.
