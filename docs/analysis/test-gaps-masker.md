# Test gaps in Masker.swift

Advisory, read-only. Source: `Sources/CheapshotCore/Mask/Masker.swift`, built against origin/main
`f9e4fb7c`; reviewed against the current tree origin/main `e5a2ec19`. Masker.swift and every test
file cited here are unchanged between the two (the #228 and #229 redaction fixes touched other
files), so the line numbers hold on both. Tests were found by grepping `Tests/` for `Masker` and
`mask`, then read to the cited lines. No test was written and no source was changed.

## Summary

Most of the masking decision logic is reached by the existing mask suite. `MaskGateTests`,
`MaskRereadTests`, `MaskSpanTests`, `MaskFenceLayoutTests`, `MaskFenceTests`,
`MaskBlankNeighbourRecheckTests`, `MaskUnionCoverageTests`, `MaskDifferentialTests`, `MaskTests`,
`VerifyTests` and `StripMetadataTests` drive the pure passes, the span attribution, the backstop,
the re-read loop, both refusals, the banded phases and the PNG write path.

The uncovered branches are narrow:

1. Error-only arms that need a failing `CGContext`, `CGImageDestination` or a malformed PNG chunk
   stream. None of these can be provoked through the public API with a valid image.
2. Two banded-path arms that no scripted test builds: `passes` asked for `.banded` on an image
   with no bands (production never asks), and `scan`'s banded floor read (`floorRead: true` plus
   a sub-floor line on a canvas taller than one band).
3. `mask`'s second blank gate, on main's unbanded page (`Masker.swift:1017`): no scripted test
   builds a banded image whose checked read is `.ok` while main's page is empty and nothing is
   boxed.
4. `mask`'s `report` swap when `Pipeline.bandsShow` is true. A banded `MaskGateTests` case runs
   the swap but asserts only boxes; the parity test asserts `report`, but its fixture is under one
   band.

As the code stands, none of these arms paints less than main: each is an error path that throws,
a refusal, an extra read that only adds boxes, or a report taken from the page main would show.
The risk is a regression no test would catch, and it is not even across the list. `scan`'s banded
floor read is in the redact engine's paint path, not only Verify's: `RedactOCR.live` passes
`floorRead: true` (`Sources/CheapshotCore/Redact/RedactOCR.swift:22`) and `Redact.image` paints
the scan's boxes (`Sources/CheapshotCore/Redact/Redact.swift:240`). If that arm broke, the engine
would paint less on a tall page with a faint line, and only a live Vision test might notice. The
`:1017` gate is a fail-closed refusal with no pin. The rest throw or only change counts.

## Branches covered

| Source branch | What it does | Test that reaches it |
|---|---|---|
| `Masker.swift:62` | `strippedPNG` refuses a file `ImageLoader.decodeFile` cannot read | `Tests/CheapshotCLITests/StripMetadataTests.swift:332` |
| `Masker.swift:63-64` | `strippedPNG` paints, encodes and reports frames | `Tests/CheapshotCLITests/StripMetadataTests.swift:182`, `:311` |
| `Masker.swift:121-130` | `findBoxes` public and internal entry | `Tests/CheapshotCoreTests/VerifyTests.swift:365` |
| `Masker.swift:158-166` | `scan` with `floorRead` false | `Tests/CheapshotCoreTests/VerifyTests.swift:314` |
| `Masker.swift:158-166`, `:162` empty arm | `scan` floor read when a pass holds a sub-floor line, no bands | `Tests/CheapshotCoreTests/VerifyTests.swift:319` |
| `Masker.swift:158-160` false arm | `scan` floor read not taken with no sub-floor line | `Tests/CheapshotCoreTests/VerifyTests.swift:324` |
| `Masker.swift:156-157`, `:167` | `scan` line count | `Tests/CheapshotCoreTests/VerifyTests.swift:355` |
| `Masker.swift:188-193` | `passes` main unbanded set | `Tests/CheapshotCoreTests/MaskGateTests.swift:110` |
| `Masker.swift:194-201` | `passes` banded set on a banded image | `Tests/CheapshotCoreTests/MaskGateTests.swift:191`, `:220` |
| `Masker.swift:211` single set | `union` with one pass set | `Tests/CheapshotCoreTests/VerifyTests.swift:365` |
| `Masker.swift:211` multi set | `union` deduped over both sets | `Tests/CheapshotCoreTests/MaskGateTests.swift:147` |
| `Masker.swift:242-245` | `boxes` reads a pass sorted without its faint lines | `Tests/CheapshotCoreTests/MaskSpanTests.swift:187` |
| `Masker.swift:253-255` | `boxes` reads a pass sorted without an unread box | `Tests/CheapshotCoreTests/MaskSpanTests.swift:201` |
| `Masker.swift:257` | `boxes` reads the text output's rendered lines | `Tests/CheapshotCoreTests/MaskFenceLayoutTests.swift:162` |
| `Masker.swift:287-290` | `renderedBoxes` with no fence parts | `Tests/CheapshotCoreTests/MaskSpanTests.swift:214` |
| `Masker.swift:293-333` | `renderedBoxes` fence path, both floor and both sides | `Tests/CheapshotCoreTests/MaskFenceLayoutTests.swift:101`, `:139` |
| `Masker.swift:372-405` | `flagged` single, whole page, pair and fence-window checks | `Tests/CheapshotCoreTests/MaskFenceTests.swift:9`, `Tests/CheapshotCoreTests/MaskSpanTests.swift:44` |
| `Masker.swift:424-438` | `flagged` blank and faint readings, gap pairs | `Tests/CheapshotCoreTests/MaskSpanTests.swift:73`, `:242` |
| `Masker.swift:447-495` | `flagged` span attribution, placeholder rule and backstop | `Tests/CheapshotCoreTests/MaskSpanTests.swift:321`, `:355` |
| `Masker.swift:496-503` | `flagged` low-confidence and unread boxes | `Tests/CheapshotCoreTests/MaskRereadTests.swift:843` |
| `Masker.swift:508` | `isBlank` | `Tests/CheapshotCoreTests/MaskSpanTests.swift:95` |
| `Masker.swift:530-533` | `spanLines` same line count | `Tests/CheapshotCoreTests/MaskSpanTests.swift:286` |
| `Masker.swift:538-549` | `spanLines` longest common subsequence, both directions | `Tests/CheapshotCoreTests/MaskSpanTests.swift:287`, `:296` |
| `Masker.swift:544` | `spanLines` `maxCells` guard | `Tests/CheapshotCoreTests/MaskSpanTests.swift:301` |
| `Masker.swift:562-566` | `interned` cache hit on repeated lines | `Tests/CheapshotCoreTests/MaskSpanTests.swift:263` |
| `Masker.swift:576` | `matchedLines` empty-input guard (the redacted side is empty once the unchanged head or tail is trimmed) | `Tests/CheapshotCoreTests/MaskSpanTests.swift:296`, `:297` |
| `Masker.swift:577-592` | `matchedLines` table and walk | `Tests/CheapshotCoreTests/MaskSpanTests.swift:287`, `:304` |
| `Masker.swift:609-631` | `unaccounted` all three checks | `Tests/CheapshotCoreTests/MaskSpanTests.swift:308`, `:363`, `:381`, `:389` |
| `Masker.swift:639-644` | `dedupe` contained and partly covered boxes | `Tests/CheapshotCLITests/MaskTests.swift:482` |
| `Masker.swift:648-651` | `covered` | `Tests/CheapshotCoreTests/MaskRereadTests.swift:373` |
| `Masker.swift:662-682` | `coveredByPaint` union, gaps, degenerate and non-finite boxes | `Tests/CheapshotCoreTests/MaskUnionCoverageTests.swift:13` to `:125` |
| `Masker.swift:686-696` | `minus` intersection and empty parts | `Tests/CheapshotCoreTests/MaskUnionCoverageTests.swift:19`, `:96` |
| `Masker.swift:700` | `pad` at 4 px and at 20 percent of a tall line | `Tests/CheapshotCLITests/MaskTests.swift:504` |
| `Masker.swift:703-706` | `painted` clip to image | `Tests/CheapshotCLITests/MaskTests.swift:505`, `Tests/CheapshotCLITests/JSONNonFiniteTests.swift:21` |
| `Masker.swift:721-724` | `paint` fills a padded box and skips an empty one | `Tests/CheapshotCLITests/MaskTests.swift:497`, `Tests/CheapshotCoreTests/MaskRereadTests.swift:507` |
| `Masker.swift:757-759` | `refusesBlank` | `Tests/CheapshotCoreTests/MaskGateTests.swift:13` to `:56` |
| `Masker.swift:794-805` | `distinctLines` line counting | `Tests/CheapshotCoreTests/MaskRereadTests.swift:599`, `:675` |
| `Masker.swift:809-826` | `sameLine` and `sameRow` | `Tests/CheapshotCoreTests/MaskRereadTests.swift:626`, `:653` |
| `Masker.swift:833-844` | `readsLine` and `overlapShare` | `Tests/CheapshotCoreTests/MaskRereadTests.swift:653` |
| `Masker.swift:854-858` | `clipped` to image, infinite bounds and no-area boxes | `Tests/CheapshotCoreTests/MaskRereadTests.swift:539` |
| `Masker.swift:864-872` | `nonFinite` and `isNullRect` | `Tests/CheapshotCoreTests/MaskRereadTests.swift:408` |
| `Masker.swift:913-937` | `rereadProvesNothing` at both sites, share rule, non-finite boxes | `Tests/CheapshotCoreTests/MaskRereadTests.swift:333`, `:563`, `Tests/CheapshotCoreTests/MaskUnionCoverageTests.swift:79` |
| `Masker.swift:953-970` | `confirmedPasses` re-run budget and banded-empty rule | `Tests/CheapshotCoreTests/MaskRereadTests.swift:217`, `:253`, `Tests/CheapshotCoreTests/MaskGateTests.swift:191` |
| `Masker.swift:973-975` | `bboxes` feeding `seen` | `Tests/CheapshotCoreTests/MaskRereadTests.swift:217` |
| `Masker.swift:997-1016`, `:1018` | `mask` first read, the checked-page blank gate, unbanded and banded main page | `Tests/CheapshotCoreTests/MaskGateTests.swift:116`, `:147`, `:161`, `Tests/CheapshotCoreTests/MaskRereadTests.swift:825` |
| `Masker.swift:1022` | `mask` thin refusal | `Tests/CheapshotCoreTests/MaskGateTests.swift:102` |
| `Masker.swift:1027-1028` | `mask` report from the checked page | `Tests/CheapshotCoreTests/RedactImageTests.swift:688` |
| `Masker.swift:1037-1043` | `mask` phase 1 `settle` | `Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:90` to `:173` |
| `Masker.swift:1045-1064` | `mask` phase 2, `added` filter and main page re-read | `Tests/CheapshotCoreTests/MaskGateTests.swift:170`, `:220`, `Tests/CheapshotCoreTests/MaskRereadTests.swift:492` |
| `Masker.swift:1071-1110` | `settle` rounds, fresh boxes, floor guard and `maxRounds` refusal | `Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:90`, `:107`, `:125`, `:151` |
| `Masker.swift:1117-1125` | `pngData` on a valid image | `Tests/CheapshotCLITests/MaskTests.swift:497` |
| `Masker.swift:1134-1151` | `dropMetadataChunks` on real encoder output | `Tests/CheapshotCLITests/StripMetadataTests.swift:146` |

## Branches with no test

| Source branch | Why no test reaches it |
|---|---|
| `Masker.swift:712-716` | `paint` canvas-creation guard. A valid `CGImage` size always creates the context, so the throw is unreachable from the tests. `Tests/CheapshotCLITests/ClipboardOutTests.swift:319` only builds the same `Masker.Failure` message by hand. |
| `Masker.swift:725` | `paint` `makeImage` guard. Same: the context always yields an image for the sizes used. |
| `Masker.swift:1119` | `pngData` encoder-creation guard. `CGImageDestinationCreateWithData` for PNG is not driven to nil by any test. |
| `Masker.swift:1123` | `pngData` `CGImageDestinationFinalize` guard. |
| `Masker.swift:1136-1138` | `dropMetadataChunks` not-a-PNG guard. Tests only pass real encoder output through `pngData`. |
| `Masker.swift:1144` | `dropMetadataChunks` truncated-chunk guard. |
| `Masker.swift:1149` | `dropMetadataChunks` trailing-bytes guard. |
| `Masker.swift:194-195`, `kind == .banded` with no bands | `passes` returns no sets. `mask` calls `.banded` only after `Bands.plan` is non-empty (`Masker.swift:1000`, `:1047`), so the empty-band case is never asked for. |
| `Masker.swift:162-163`, non-empty arm | `scan`'s banded extra floor read (`renderedBoxes` of `ocr.mainFloor`). The only scripted `floorRead: true` tests use a 120 px canvas whose `mainFloor` calls `XCTFail` (`Tests/CheapshotCoreTests/VerifyTests.swift:312`), so no scripted test runs the arm. It paints for the redact engine, not only for Verify: `RedactOCR.live` passes `floorRead: true` (`Sources/CheapshotCore/Redact/RedactOCR.swift:22`) and `Redact.image` paints the scan's boxes (`Sources/CheapshotCore/Redact/Redact.swift:240`). The live large-page test sends tall pages through the same scan (`Tests/CheapshotCoreTests/RedactLargePageTests.swift:43`, via `Tests/CheapshotCoreTests/RedactImageTests.swift:407`), so the arm may run there when Vision returns a sub-floor line, but nothing isolates or asserts it. |
| `Masker.swift:1015-1017`, main-page disjunct | The blank gate on main's unbanded page: a banded image whose checked read is `.ok` but whose main page (`mainShown`) is empty, with no box. The scripted blank-gate tests are all under one band (`Tests/CheapshotCoreTests/MaskRereadTests.swift:799-801`, `:825`; `Tests/CheapshotCoreTests/MaskGateTests.swift:116`), and the banded gate tests give main's page the checked read's lines (`Tests/CheapshotCoreTests/MaskGateTests.swift:88`). The banded differential fuzz can generate a page whose lines main's passes all miss (`Tests/CheapshotCoreTests/MaskDifferentialTests.swift:1153-1154`), but it only tallies the outcome. |
| `Masker.swift:1029-1034`, `Pipeline.bandsShow` true | The `report` swap to `mainRedacted.report`. It runs in `Tests/CheapshotCoreTests/MaskGateTests.swift:147` (main's page holds the token and the banded checked page does not, so `bandsShow` is true), but that test asserts boxes only (`:157`). `Tests/CheapshotCoreTests/RedactImageTests.swift:688` asserts `mask.report`, but its fixture is 440 px tall (`:31`, `:39`), under `Bands.height` 512 (`Sources/CheapshotPortable/OCR/Bands.swift:18`). `MaskDifferentialTests` compares boxes and rounds only (`Tests/CheapshotCoreTests/MaskDifferentialTests.swift:273-282`), so a banded image's `report` is never asserted. |

## Follow-ups

1. Add a pure test for the `dropMetadataChunks` failure arms (`pngData` rethrows them) by calling
   `Masker.dropMetadataChunks` with hand-built bytes: a non-PNG signature, a chunk whose length
   runs past the data, and a valid PNG with trailing bytes. No image or Vision call needed.
2. Do this one first: add a scripted `scan(floorRead: true)` test on a canvas taller than
   `Bands.height` with one sub-floor line, and a `mainFloor` that returns a hit. Assert the hit is
   boxed. This covers the banded extra arm at `Masker.swift:162-163`, which the redact engine
   paints from.
3. Add a scripted `mask` test on a banded image whose checked read is `.ok` with clean lines,
   whose `mainFloor` returns nothing, and whose passes box nothing; assert `blankRefusal`. This
   pins the main-page gate at `Masker.swift:1017`.
4. Add a `mask` report test on a banded image whose main page is the one `Pipeline.bandsShow`
   picks, and assert `MaskResult.report` equals the main page's counts. The setup in
   `Tests/CheapshotCoreTests/MaskGateTests.swift:147` already runs the swap, so one more
   assertion there pins `Masker.swift:1029-1034`.
5. Add an internal `passes(image, ocr:, kind: .banded)` test on a short image asserting it returns
   no sets. Cheap, pure with a scripted source.
6. Leave the `paint` and `pngData` guard arms alone unless a failure can be injected. They throw
   `Masker.Failure(.error)`, and the CLI already maps that kind; the cost of a test seam is higher
   than the value.
