# Notes: Bands and ReadCoverage rules (advisory)

Advisory note for CHE-660. Read-only: no source or test file changed. Citations are to origin/main `e5a2ec19`. It explains how a tall image is split into OCR bands and how read coverage is judged, citing the code and tests that hold each rule.

## Purpose

- `Bands` is the pure half of banded OCR (CHE-133, CHE-203): it decides where full-width horizontal bands go on a tall image and how their lines merge with the whole-image pass (`Sources/CheapshotPortable/OCR/Bands.swift:8-14`). Bands are full width on purpose, so no vertical seam exists and a keyword and its value on one line always land in the same request (`Bands.swift:10-13`). The requests themselves run in `OCR.recognize` (`Sources/CheapshotCore/OCR/OCR.swift:85-145`).
- Constants: band height 512 px (`Bands.swift:18`), overlap 192 px (`Bands.swift:21`), edge tolerance 3 px (`Bands.swift:23`), cap 40 bands (`Bands.swift:25`), stride 320 px (`Bands.swift:27`). The height is the value gate G1 picked, and the measurement test asserts it (`Tests/CheapshotCoreTests/OCRBandingMeasurementTests.swift:147-148`).
- `ReadCoverage` judges whether a read covers the text a fast probe found (`Sources/CheapshotPortable/OCR/ReadCoverage.swift:8-13`). It measures place, not line count, because the fast pass splits one line into several boxes (`ReadCoverage.swift:9-12`). Thresholds: 0.5 of a probe box's area (`ReadCoverage.swift:15`), 0.85 of usable probe boxes (`ReadCoverage.swift:17`), at least 5 usable boxes (`ReadCoverage.swift:19`).

## Flow

Banded read path:

1. `OCR.recognize` plans bands with `Bands.plan` (`OCR.swift:100`), refuses a plan over `Bands.maxBands` before any Vision request (`OCR.swift:102-105`), reads the whole image (`OCR.swift:107`), and returns the whole pass unchanged when there are no bands (`OCR.swift:108`).
2. `Bands.plan` starts at top 0, advances by `height - overlap`, and anchors the last band to the image bottom so every band has full height (`Bands.swift:33-43`). It returns empty for an image at or under one band height (`Bands.swift:34`).
3. `OCR.readBands` crops each band full width at native scale, reads it, offsets boxes down by the band top, and calls `Bands.merge` (`OCR.swift:123-145`, merge at `OCR.swift:139`).
4. `Bands.merge` implements rules 1 to 5 (`Bands.swift:59-189`):
   - Rule 1 keeps every whole-pass line verbatim and first (`Bands.swift:60`, `Bands.swift:183`).
   - Rule 2 drops a band line cut by an interior edge (`Bands.swift:61`, cut test `Bands.swift:47-51`, applied at `Bands.swift:100-103`).
   - Rule 3 adds an uncut band line only when the whole pass covers less than half its box; a covered line stays off the page, but a differing overlapping reading goes to `alternates` so mask still sees it (`Bands.swift:62-65`, applied `Bands.swift:104-109`).
   - Rule 4 collapses overlapping readings from different bands to one line, keeping the reading farther from its band's edges, with the other as an alternate, and decides a row read as pieces against one line as a group (`Bands.swift:66-82`, applied `Bands.swift:122-181`).
   - Rule 5 keeps a cut line that nothing covers by half at confidence 0 so mask paints it and the text floor drops it (`Bands.swift:83-85`, applied `Bands.swift:185-188`).
5. `OCR.readBands` filters merged lines by `minConfidence`, so rule 5 fragments and unread boxes fall under a positive floor (`OCR.swift:141-144`). Unread boxes are kept beside the merge, not in it (`OCR.swift:135-143`).

Coverage and thin checks:

1. `ReadCoverage.unread` lists usable probe boxes with less than half their area under the union of usable read boxes (`ReadCoverage.swift:24-36`).
2. `ReadCoverage.isThin` returns true when the probe failed, or when at least 5 usable boxes exist and fewer than 85 percent are covered (`ReadCoverage.swift:43-49`).
3. `OCR.checked` runs the fast probe, re-probes once on failure, retries when the pass is thin, and keeps the pass with fewer unread probe boxes (`OCR.swift:295-330`, retry decision at `OCR.swift:303-304`, thin flag at `OCR.swift:315`, keep at `OCR.swift:323-330`). `OCR.needsRetry` also triggers on `ReadCoverage.isThin` (`OCR.swift:351-357`).
4. Mask refuses a thin read (`Sources/CheapshotCore/Mask/Masker.swift:1020-1022`). The redact engine adds a low-confidence paint box for each fast line the checked read leaves unread (`Sources/CheapshotCore/Redact/Redact.swift:413-428`, unread at `Redact.swift:421`).
5. On a banded image the text path reads main's unbanded page too and emits it when the banded page may show what main hid (`Sources/CheapshotCore/Pipeline/Pipeline.swift:377-399`, guard at `Pipeline.swift:412-429`); mask mirrors the report choice (`Masker.swift:1029-1035`).
6. Mask reads banded passes as a superset of main's passes, with each alternate as its own one-line page (`Masker.swift:186-202`), in a second phase after main's loop settles (`Masker.swift:997-1050`).

## Edge cases

- Image at or under one band height: `Bands.plan` returns empty, so the read is the unbanded whole pass byte for byte (`Bands.swift:30-34`, `OCR.swift:108`). `BandsTests.testNoBandsAtOrUnderOneBandHeight` pins the boundary (`Tests/CheapshotPortableTests/BandsTests.swift:19-24`).
- Non-positive stride: `plan` returns empty when `bandHeight <= overlap`, which also prevents an endless loop (`Bands.swift:34`).
- Over the band cap: more than 40 bands throws before any request, and the error states the tallest read as 12,992 px (`OCR.swift:102-105`, constants `Bands.swift:24-27`). `BandsTests.testTheTallestReadIsFortyBands` pins 40 and 41 (`BandsTests.swift:42-46`).
- Seams: a band line within 3 px of an interior band edge is cut (`Bands.swift:22-23`, `Bands.swift:47-51`). The image's own top and bottom are not seams (`Bands.swift:49-50`, `BandsTests.swift:366-375`).
- Seam proof bound: `BandsTests.testEveryLineUnderTheOverlapBoundIsUncutInSomeBand` proves lines up to `overlap - 2 * edge`, 186 px, are uncut in at least one band (`BandsTests.swift:50-65`, bound from `Bands.swift:21-23`).
- Lines taller than the proof bound: rule 5 keeps a cut fragment at confidence 0 when no kept line covers half of it, so mask paints it and the text path drops it (`Bands.swift:83-85`, `Bands.swift:185-188`, `OCR.swift:119-122`, `OCR.swift:143`). `BandsTests.testALineTallerThanTheOverlap` pins whole-pass survival and the no-cover case (`BandsTests.swift:120-134`).
- Last band anchored to the bottom: it can sit a few pixels below the band before it, so one line can be held by three bands (`Bands.swift:80-82`), pinned by `BandsTests.testALineHeldByThreeBandsIsOneLine` (`BandsTests.swift:180-194`).
- Two-line secret across a seam: the cut second line is replaced by the uncut reading so the pair stays adjacent (`Bands.swift:61`, `BandsTests.swift:138-151`).
- Row split into pieces versus one line: the group rule replaces the row only when every new reading beats the old margins, with ties keeping the earlier readings (`Bands.swift:142-154`), pinned by the CHE-223 and CHE-397 tests (`BandsTests.swift:198-304`) and the two-row cases (`BandsTests.swift:310-363`).
- Duplicate inside a winning tall box: the piece becomes an alternate, not a second page line (`Bands.swift:158-169`, `BandsTests.swift:346-363`).
- Degenerate or non-finite boxes: `ReadCoverage.usable` drops them from both sides (`ReadCoverage.swift:52-57`), and `Bands.coveredShare` treats a box with no usable area as fully covered (`Bands.swift:194-202`). `ReadCoverageTests.testDegenerateBoxesNeverTrapOrCount` covers NaN, infinity, null, zero and negative sizes (`Tests/CheapshotPortableTests/ReadCoverageTests.swift:137-153`).
- Failed probe: `isThin` returns true (`ReadCoverage.swift:43-45`), and `OCR.checked` re-probes once before judging (`OCR.swift:301-302`).
- Fewer than 5 usable probe boxes: never thin, so a photo is not refused (`ReadCoverage.swift:46`, `ReadCoverageTests.swift:113-121`).
- Exact union: `unionArea` sweeps x-edges and merges y-ranges so overlapping read boxes are not counted twice (`ReadCoverage.swift:62-81`), pinned by `ReadCoverageTests.testOverlappingReadBoxesAreNotCountedTwice` and `testPartialOverlapUsesTheUnion` (`ReadCoverageTests.swift:82-96`).
- Band crop failure or wrong size ends the read; there is no partial page (`OCR.swift:129-131`).
- Text path guard: main's unbanded page is emitted when a line main altered shows in the banded text, when a written line is missing, or when a hidden span shows (`Pipeline.swift:402-429`), pinned by `Tests/CheapshotCoreTests/PipelineBandsGuardTests.swift:17-276`.

## Test coverage

| Area | Tests | What they prove |
|---|---|---|
| Plan and seam | `BandsTests.testNoBandsAtOrUnderOneBandHeight` (`BandsTests.swift:19`), `testThePlanCoversEveryRowWithFullHeightBands` (`BandsTests.swift:26`), `testTheTallestReadIsFortyBands` (`BandsTests.swift:42`), `testEveryLineUnderTheOverlapBoundIsUncutInSomeBand` (`BandsTests.swift:50`) | Band tops, full coverage, the 40-band cap, and the seam proof up to 186 px |
| Merge rules | `BandsTests` merge cases (`BandsTests.swift:69-375`) | Rules 1 to 5, alternates, cut fragments, three-band holds, piece groups, duplicates |
| Merge fuzz | `Tests/CheapshotPortableTests/BandsDifferentialTests.swift:77-163` | 3,000 seeded pages (20,000 with `CHEAPSHOT_LARGE_FUZZ=1`): page-once, text preserved, fragments, single-line rule parity |
| Coverage unit | `ReadCoverageTests` (`ReadCoverageTests.swift:23-154`) | Unread sets, thin boundaries, union exactness, degenerate boxes, G1 split shapes |
| Coverage fuzz | `Tests/CheapshotPortableTests/ReadCoverageDifferentialTests.swift:71-123` | Old count rule implies the new one where no read box spans two probe boxes, and monotonicity |
| Text path | `Tests/CheapshotCoreTests/BandsTextPathTests.swift:22-53` | A value a tall box spans is redacted in the emitted text |
| Text guard | `Tests/CheapshotCoreTests/PipelineBandsGuardTests.swift:17-276` | Main's page is emitted when the banded page may show what main hid |
| Mask union | `Tests/CheapshotCoreTests/MaskUnionCoverageTests.swift:7-126` | Paint coverage by a union of rects |
| G1 measurement | `Tests/CheapshotCoreTests/OCRBandingMeasurementTests.swift:45-152` | Skipped unless `CHEAPSHOT_MEASURE=1`; picks and asserts `Bands.height` |

Run the pure tests without Vision:

```
swift build --build-tests && swift test --filter 'BandsTests|ReadCoverageTests|BandsDifferentialTests|ReadCoverageDifferentialTests'
```

The G1 measurement needs the Vision lock and two runs that agree:

```
CHEAPSHOT_MEASURE=1 vision-lock.sh swift test --filter OCRBandingMeasurementTests
```

## Follow-ups

Advisory only; no source or test file changed.

1. Seam proof bound is tight, and the rule 5 comment uses the wrong threshold. The proof covers lines up to 186 px (`overlap - 2 * edge`), and `overlap` is 192 (`Bands.swift:19-23`, `BandsTests.swift:53`). The bound cannot be widened to `overlap`: a line 187 px or taller whose top sits just under 3 px below band k+1's top also ends within 3 px of band k's bottom, so `isCut` marks it in both bands (`Bands.swift:47-51`) and it falls to rule 5, painted but dropped from text (`Bands.swift:185-188`, `OCR.swift:143`). The code comment on `overlap` already states the 186 px bound (`Bands.swift:19-20`), but the rule 5 comment names "a line taller than the overlap" (`Bands.swift:83-84`), which misses the 187 to 192 px band. The comment should name `overlap - 2 * edge`.
2. Comment overstates rule 5. `Bands.swift:84` says a line taller than the overlap is "cut in every band". A line between the overlap and the 512 px band height can still sit uncut in one band; the differential test handles that case (`BandsDifferentialTests.swift:121-133`). The comment should say "may be cut in every band".
3. `Bands.plan` has no internal cap. Only `OCR.recognize` refuses a plan over `Bands.maxBands` (`OCR.swift:102`); `plan` itself returns every top (`Bands.swift:33-43`). Today `Masker` only tests emptiness (`Masker.swift:162`, `Masker.swift:194`, `Masker.swift:1000`), so it is safe. A future caller that iterates the plan must repeat the cap.
4. `ReadCoverage.unread` returns the original probe rect, not the standardized usable one (`ReadCoverage.swift:33-34`). Current callers use only emptiness or count (`Redact.swift:421`, `OCR.swift:325-326`), so nothing paints from it. A future caller that paints from the returned rects should standardize first.
5. Group merge complexity. Rule 4's union-find, margin comparison and duplicate handling (`Bands.swift:122-181`) are covered by targeted examples and the differential fuzz, but no test asserts the invariant "no bare value sits beside a tall line carrying it" across random pages. A property test for that invariant would harden the highest-risk part.
6. Band cap is user-facing. Images taller than 12,992 px are refused with a message (`OCR.swift:102-105`). If tall PDF pages are expected, the limit deserves a note in the user docs rather than only in the error string.
