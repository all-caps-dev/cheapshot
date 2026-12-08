# PDFSource: PDF page reading and the OCR fallback (CHE-655 advisory)

Advisory note, no source or test changes. It covers how `Sources/CheapshotCore/PDF/PDFSource.swift`
reads a page, which callers reach it, the checks that decide the lane, the tests behind them and the
gaps left. Citations are to origin/main `e5a2ec19` (written against `a63fa96d`; line numbers rechecked after the rebase).

## Purpose

`PDFSource` turns a PDF into text with two lanes per page, `.text` and `.scan`
(`Sources/CheapshotCore/PDF/PDFSource.swift:12`). The type comment states the contract: the text
lane is PDFKit's layer with fonts, the scan lane is the page rendered at 2x and OCR'd, and the layer
is kept only when it accounts for what the page shows (`PDFSource.swift:39-49`). A garbled or gappy
layer is replaced by OCR (`README.md:73`).

The public entry `pages(of:range:minConfidence:forceOCR:)` returns a `PDFDocumentResult` with the
path, SHA-256, page count and pages (`PDFSource.swift:74-77`, `:32-37`). Each page carries its lane,
lines, rendered pixel size, OCR status, and the `retried` and `thin` flags
(`PDFSource.swift:14-30`).

Callers:

- `Pipeline.readPDF` reads the document, redacts the whole text and rebuilds each page's lines
  (`Sources/CheapshotCore/Pipeline/Pipeline.swift:620-628`).
- `Pipeline.read(path:)` is the one dispatcher the CLI and apps share, and sends a `.pdf` name here
  (`Pipeline.swift:734-744`).
- The CLI file lane calls that dispatcher with `pages` and `forceOCR`
  (`Sources/CheapshotCLI/Runner.swift:662-666`) and prints the per-page JSON
  (`Runner.swift:758-764`).
- The CLI clipboard branch reads a copied PDF by calling `Pipeline.readPDF` directly, not the
  dispatcher (`Runner.swift:851-865`).
- The CLI test helper `LegacyCLI` calls `PDFSource.pages` directly and mirrors the old payload
  (`Tests/CheapshotCLITests/LegacyCLI.swift:183-199`).

Not in this flow: `cheapshot redact`'s PDF path draws the crop box with `PDFSource.renderCropBox`
(`Sources/CheapshotCore/Redact/RedactPDF.swift:222`) and OCRs each page through the image engine
(`RedactPDF.swift:243`). It never calls `pages`, so lane selection does not apply there
(`RedactPDF.swift:1-20`).

## Flow

1. Open and validate. `PDFDocument(url:)` opens the file (`PDFSource.swift:88`). A locked document is
   refused (`:92`) because it still opens, reports a page count, and hands back nil `string` and
   blank renders (`:90-91`). A document with no pages is refused (`:94`). The range defaults to the
   whole document and must sit inside `1...count` (`:95-98`).
2. Per page. The page is fetched by index (`:101-103`). `pixelSize` takes the media box, swaps the
   axes for a quarter turn (`:131-133`), rounds at `renderScale` 2 (`:57`, `:134`) and refuses a
   non-finite, empty or over-cap side (`:136-137`, `:247`). A nil size is a `Failure`
   (`:144-146`).
3. Render. A white RGBA bitmap at that size (`:291-297`), scale only, then `page.draw(with:
   .mediaBox, to:)` (`:298-299`). The draw call maps the box itself, origin and rotation included,
   so no translate is added (`:287-289`).
4. OCR. Every page is rendered and OCR'd (`:149`, `:152`; `README.md:73`). The reader is
   `checkedOCR`, which is `OCR.recognizeLayoutChecked(..., banded: false)` (`PDFSource.swift:81-83`).
   That pass carries the cold-start retry and thin check (`Sources/CheapshotCore/OCR/OCR.swift:268-283`)
   and reports `status`, `retried` and `thin` (`OCR.swift:222-247`; `PDFSource.swift:20-29`).
5. Lane decision. `forceOCR` skips it (`PDFSource.swift:156`). Otherwise the layer needs at least
   `scanLaneThreshold` 20 non-whitespace characters (`:56`, `:156`) and `layerMisses` must return 0
   (`:157`). `layerMisses` normalises both sides to letter-only lowercase words (`:187-194`), builds
   adjacent word pairs (`:196-198`), judges only OCR lines with at least `minimumLinePairs` 3 pairs
   (`:60`, `:177`), and counts a line as missing when more than `missingLineShare` 0.5 of its pairs
   are absent from the flattened layer (`:66`, `:179`). The layer is flattened so its pairs cross
   layer line breaks (`:174`; pinned at `Tests/CheapshotCoreTests/PDFLayerMissTests.swift:37-44`).
6. Text lane. `textLines` emits one line per non-blank layer line, with selection bounds converted
   to a top-left origin and `fenced` set when the first glyph's font is fixed pitch
   (`PDFSource.swift:207-231`). Fonts come from one page-level attributed string, and a length
   mismatch fences nothing, the safe direction (`:210-211`, `:224-227`). macOS uses
   `NSFont.isFixedPitch`, iOS the mono symbolic trait, and anything else is false (`:235-243`).
7. Output and downstream. `text(of:)` writes `--- page N ---` and then `Layout.text`, which wraps
   fenced runs in code fences (`PDFSource.swift:110-112`;
   `Sources/CheapshotPortable/OCR/Layout.swift:385-386`). `Pipeline.readPDF` redacts the whole text,
   then rebuilds each page's lines from the redacted text and withholds pages that do not line up
   (`Pipeline.swift:620-628`, `:173-222`, `:246-250`). Image tokens are estimated from the rendered
   size (`Pipeline.swift:624`). The CLI reports `lane`, `width`, `height` and redacted `lines` per
   page and deliberately omits `ocr_status`, `retried` and `thin` (`Runner.swift:758-764`;
   `Pipeline.swift:618-619`).

## Edge cases

- A garbled layer with enough characters falls to the scan lane through `layerMisses`
  (`PDFSource.swift:173-181`; `Tests/CheapshotCoreTests/PDFSourceTests.swift:87-98`).
- A layer under 20 non-whitespace characters falls to the scan lane by threshold
  (`PDFSource.swift:56`, `:156`).
- A layer that silently drops a line falls to the scan lane (`PDFSourceTests.swift:101-106`).
- A faithful layer stays on the text lane (`PDFSourceTests.swift:109-114`).
- `forceOCR` skips a good layer (`PDFSource.swift:156`; `PDFSourceTests.swift:116-122`;
  `Tests/CheapshotCLITests/RunnerTests.swift:618-625`).
- A locked document is refused before any page work (`PDFSource.swift:92`;
  `PDFSourceTests.swift:258-270`; `RunnerTests.swift:629-655`).
- A document with no pages is refused (`PDFSource.swift:94`).
- A range outside `1...count` is refused (`PDFSource.swift:96-98`;
  `PDFSourceTests.swift:246-253`). The lower-bound half of that guard has no test that starts a
  range below 1.
- A nil page is refused (`PDFSource.swift:101-103`).
- An absurd media box makes `pixelSize` nil, `process` throws (`PDFSource.swift:144-146`), and the
  document loop rethrows (`:104`), so the whole read fails and nothing partial is returned
  (`:126-128`; `PDFSourceTests.swift:601-621`; pins in
  `Tests/CheapshotCoreTests/PDFPixelSizePinTests.swift:56-144`).
- A quarter-turned page gets swapped axes so it does not render blank (`PDFSource.swift:131-133`;
  `PDFSourceTests.swift:345-359`).
- A media box that does not start at the origin is not shifted twice (`PDFSource.swift:287-289`;
  `PDFSourceTests.swift:361-374`).
- An unallocatable bitmap or a nil image is a `Failure` (`PDFSource.swift:291-295`, `:300`).
- OCR errors are not caught in `process` (`PDFSource.swift:152`) and the loop rethrows (`:104`), so
  one Vision error fails the document. A spent read budget is rethrown on purpose
  (`OCR.swift:310-312`).
- `ocrStatus` on a text-lane page describes the OCR, not the layer lines (`PDFSource.swift:20-25`),
  and is nil only on a hand-built page (`:24`; `PDFSourceTests.swift:239-244`). A text-lane page
  keeps its layer when the OCR read is empty, because an empty read has no lines to miss
  (`PDFSource.swift:156-157`); that case has no test.
- `thin` is reported (`PDFSource.swift:26-29`) and not printed by the CLI
  (`Pipeline.swift:618-619`; `Runner.swift:758-764`; pinned at `RunnerTests.swift:560-563`).
- `textLines` strips trailing whitespace (`PDFSource.swift:216`), skips blank lines (`:217`), gives
  a zero box when no selection is available (`:218-223`), and fences nothing when the attributed
  index space does not match `page.string` (`:211`, `:224-227`). Only the agreeing case is tested
  (`PDFSourceTests.swift:625-631`).
- `layerMisses` boundaries: exactly half missing is not a miss, because the share test is strict
  (`PDFSource.swift:66`, `:179`; `PDFLayerMissTests.swift:24-31`), and two-pair lines are never
  judged (`PDFSource.swift:60`, `:177`; `PDFLayerMissTests.swift:13-20`).
- Word normalisation covers ligatures, lowercase, letters only, two or more letters and letters at
  least half of the token (`PDFSource.swift:187-194`;
  `Tests/CheapshotCoreTests/PDFWordPairTests.swift:13-40`). Accents are not asserted
  (`PDFWordPairTests.swift:10`).
- `renderCropBox` is a separate path used by flattened redaction. It caps side and area
  (`PDFSource.swift:247-251`, `:261-285`) and refuses nil rather than clamping (`:255-260`; tests
  at `PDFSourceTests.swift:432-595`). `pixelSize` has no area cap (`PDFSource.swift:124-128`), so a
  spec-conforming 14,400 pt square page asks for 28,800 x 28,800 pixels at 2x, about 3.3 GB of
  RGBA, and relies on `render` failing if the allocation cannot be made (`:291-295`).
- `sha256` reads the whole file into memory (`PDFSource.swift:68-71`) and runs after the page loop
  (`:106`), so the file is read once by PDFKit and once by `Data(contentsOf:)`.

## Test coverage

| Area | Tests | Notes |
|---|---|---|
| Lane decision | `PDFSourceTests.swift:87-136`; `PDFLayerMissTests.swift:13-44`; `PDFWordPairTests.swift:13-40` | Garbled layer, dropped line, faithful layer, `forceOCR`, miss counting, pair boundaries, word normalisation |
| Text lane geometry and fences | `PDFSourceTests.swift:138-161`, `:625-631`; `PDFLayerMissTests.swift:49-55` | Boxes, top-left origin, Menlo fence, proportional font, attributed index agreement |
| Checked OCR reporting | `PDFSourceTests.swift:196-244`; `Tests/CheapshotCoreTests/PipelineTests.swift:99-116`; `Tests/CheapshotCoreTests/OCRCallerPinTests.swift:50`, `:56-70` | Scripted retry, empty after retry, text-lane status, real Vision status, unbanded caller pin |
| Render geometry | `PDFSourceTests.swift:345-374`, `:432-595`; `PDFPixelSizePinTests.swift:56-144` | Rotation, offset box, crop box size and clip, DPI refusals, side and area caps, pixel size pins |
| Input errors | `PDFSourceTests.swift:246-278`; `RunnerTests.swift:629-655` | Range, missing file, locked document, SHA-256 |
| Redaction on PDF lanes | `Tests/CheapshotCoreTests/RedactLinesWithheldTests.swift:194-256`; `PipelineTests.swift:82-116` | Lines rebuilt from redacted text, withheld pages, cross-page rule on both lanes |
| CLI payload | `RunnerTests.swift:537-577`, `:605-616`, `:618-625`; `Tests/CheapshotCLITests/ClipboardModeTests.swift:123-146`, `:211-221`; `Tests/CheapshotCLITests/OptionsTests.swift:150-161` | Page lanes and payload keys, garbled layer, `--force-ocr`, copied PDF, blank PDF, flag parsing |
| Old CLI shape | `Tests/CheapshotCLITests/LegacyCLI.swift:183-199` | Mirrors the historical read and payload for CLI-level lane tests |

Gaps in coverage:

1. No test for a range that starts below 1 (`PDFSource.swift:96`).
2. No test that one unusable page fails a multi-page document. The absurd-box test is single page
   (`PDFSourceTests.swift:601-621`).
3. No test for an OCR throw propagating out of `pages` (`PDFSource.swift:152`, `:104`).
4. `forceOCR` through the checked reader does not pin `ocrStatus`, `retried` or `thin`
   (`PDFSource.swift:156`); this was already noted in `docs/analysis/review-PR-176.md` item 7.
5. No test for the attributed index-space mismatch (`PDFSource.swift:211`), only agreement
   (`PDFSourceTests.swift:625-631`).
6. No test for accents in `words` (`PDFSource.swift:187-194`; `PDFWordPairTests.swift:10`).
7. No test for a text-lane page whose checked OCR is empty (`PDFSource.swift:156-157`).
8. No test for `render` allocation failure or a nil `makeImage` (`PDFSource.swift:291-295`, `:300`).
9. No test for `sha256` on a missing file (`PDFSource.swift:68-71`).
10. The CLI payload hides OCR status (`RunnerTests.swift:560-563`), so JSON consumers cannot tell a
    blank scan page from a failed read.

## Follow-ups

Advisory only. Each item could be filed as its own card; none changes what is hidden.

1. Area cap asymmetry. `pixelSize` caps the side only and `render` draws whatever size it is given (`PDFSource.swift:136-137`,
   `:247`), while `renderCropBox` caps area at 100 megapixels (`:251`, `:272-273`). A 14,400 pt
   square page is 829 million pixels at 2x (`:124-128`), and on iOS the allocation may jetsam the
   process rather than return nil, which is why `renderCropBox` caps area (`:248-251`). Consider the
   same area cap in `pixelSize`, with the same fail-closed refusal. That refuses a page main could
   not reliably raster, so it cannot hide more.
2. Per-page OCR failure. One thrown OCR error fails the whole document (`PDFSource.swift:152`,
   `:104`). Either keep fail closed and document it, or record the failed page as a scan lane with
   an explicit status so the rest of the document survives. Any change must not turn a failed read
   into a text-lane page.
3. Hash cost. `sha256` reads the whole file into memory (`PDFSource.swift:68-71`) on top of PDFKit's
   own read. Streaming the hash would matter only for very large PDFs.
4. OCR as ground truth. A line OCR does not see cannot be counted against the layer
   (`PDFSource.swift:173-181`), so a layer and a failed OCR can agree by both being wrong. A cheap
   structural cross-check, such as layer line count against OCR line count, could be added as an
   extra signal, never as a replacement for the pair comparison.
5. CLI JSON. Add `ocr_status`, `retried` and `thin` to PDF pages, or a summary, so a blank scan page
   and a failed read are distinguishable (`Runner.swift:758-764`). The current absence is pinned by
   `RunnerTests.swift:560-563`, so the change has to be deliberate.
6. Close coverage gaps 1 to 3: a range starting below 1, a multi-page document with one unusable
   page, and an OCR throw from `pages`.
