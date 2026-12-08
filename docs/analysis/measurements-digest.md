# Measurements digest

Advisory read-only digest of the four files in `docs/measurements/`. Each entry states what was measured, the reported result (quoted and cited), and whether the source it measured has changed since. Staleness was judged with `git log` on the measured source files, against the current tree origin/main e5a2ec19 (rechecked in the morning review). No measurement file was edited.

## Summary

| Measurement | What it measured | Reported result | Stale |
|---|---|---|---|
| `docs/measurements/loader-diff-2026-11.md` | `ImageLoader.load(path:)` vs the mask loader's old thumbnail-with-transform decode | Largest rotated-HEIC channel difference 114; PNG and both JPEG series equal | Yes, the two-path comparison is historical |
| `docs/measurements/mask-fence-cost-2026-11.md` | Pure half of `Masker.boxes` with 2 to 1600 fence lines | 1600-fence page +55.0% over the 2-fence page | Likely, `Masker.swift` reworked 10 times since |
| `docs/measurements/pdf-redact-2026-11.md` | `Redact.pdf` size and warm time, OCR stubbed | 440 to 777 KB a page at 144 DPI; 685 to 1388 KB at 200 DPI | Possibly, `RedactPDF.swift` is unchanged but other files on the `Redact.pdf` path differ |
| `docs/measurements/token-rule-scaling-2026-11.md` | Redactor scaling on repeated "token: " input | SECRET keyword-assignment rule takes 85 percent of time at 200000 chars; linear | Likely, `Rule.swift` and `Redactor.swift` changed 13 times since, two of them (#228, #229) on the SECRET keyword-assignment rule itself |

The two measurements whose source moved the most (`mask-fence-cost`, `token-rule-scaling`) are the ones whose numbers a reader is most likely to reuse. The PDF and loader reports are narrower: each measured a change that has since landed or been superseded.

## Measurements

### loader-diff-2026-11.md

Compared `ImageLoader.load(path:)` against the thumbnail-with-transform decode the mask loader used before CHE-65, over 40 synthetic files (PNG, JPEG at two qualities, HEIC, plus a greyscale HEIC control) at EXIF orientations 1 to 8. The reported result: "Across every comparable row the largest per-channel difference was 114" (`docs/measurements/loader-diff-2026-11.md:60`). PNG and both JPEG series agreed exactly; HEIC differed only on rotated files, in chroma, with luma unchanged (`docs/measurements/loader-diff-2026-11.md:64`).

### mask-fence-cost-2026-11.md

Measured the pure half of `Masker.boxes` on synthetic pages, best of 3, isolating fence lines as the only difference. The reported result: "The 1600-fence page took +55.0% against the 2-fence page on this build" (`docs/measurements/mask-fence-cost-2026-11.md:23`). The trim it proposes was not implemented at measurement time (`docs/measurements/mask-fence-cost-2026-11.md:25`).

### pdf-redact-2026-11.md

Measured `Redact.pdf` with builtin rules, JPEG quality 0.85, OCR stubbed to read nothing. The reported result: "Measured: 440 to 777 KB a page at 144 DPI, 685 to 1388 KB at 200 DPI" (`docs/measurements/pdf-redact-2026-11.md:36`). The plan's 150 to 400 KB a page guess was low, and the Vision share of the time stayed open because Vision failed on the measuring host (`docs/measurements/pdf-redact-2026-11.md:12`).

### token-rule-scaling-2026-11.md

Measured Redactor scaling on repeated "token: " input, full Redactor and isolated rules. The reported result: "The rule responsible for the cost on this shape is the SECRET keyword-assignment rule, which takes 85 percent of the full-redactor time at 200000 characters" (`docs/measurements/token-rule-scaling-2026-11.md:36`). Every doubling ratio was near 2, so the growth was linear on that shape (`docs/measurements/token-rule-scaling-2026-11.md:36`).

## Possibly stale

### loader-diff-2026-11.md

Measured at `c334a04` on the PR #55 branch on 2026-11-28. `Sources/CheapshotCore/OCR/ImageLoader.swift` changed twice since: `ed9bbe3a` on 2026-11-28 (`#if os(macOS)` guards, no decode change) and `3f20a598` on 2026-12-03 (CHE-65, "Mask and allow decode through ImageLoader; Masker.loadPixels removed"). The second commit is the change this measurement informed: it removed the thumbnail path and moved mask and allow decode onto `ImageLoader.load`. The two-path comparison is therefore historical. The finding still records why CHE-65 landed, but there is no longer a live second path to compare against.

### mask-fence-cost-2026-11.md

Measured at `df034cb` on 2026-11-29, landed as `0e0935b0` (which adds 6 lines to `Masker.swift` over `df034cb`). `Sources/CheapshotCore/Mask/Masker.swift` changed 10 times since, through 2026-12-05: `5ac96dcb` (#78), `5b1767c5` (#91), `c8904747` (#95), `58489736` (#121), `e6812975` (#152), `3f20a598` (#159), `ee45fc9c` (#194), `30734dc7` (#204), `23553dc3` (#215), `218ee3fb` (#185). Several touch `boxes`, `flag` or `renderedBoxes`, the path this measurement isolates. The +55.0% figure should be rerun before it is quoted against current `main`.

### pdf-redact-2026-11.md

Measured at `ee16a4a3` on 2026-12-04, on the branch that landed as the squash-merge `218ee3fb` (#185, CHE-67, 68, 75, 79, 13, 80, 81, "Redact engine: verified image and PDF redaction with the batch CLI"), which also added this report to main. `Sources/CheapshotCore/Redact/RedactPDF.swift` itself is byte-identical between `ee16a4a3` and origin/main e5a2ec19 (`git diff ee16a4a3 origin/main -- Sources/CheapshotCore/Redact/RedactPDF.swift` is empty), and no commit after `218ee3fb` touches `Sources/CheapshotCore/Redact/` or `Mask/`. Other files on the measured `Redact.pdf` page loop do differ from `ee16a4a3`: `Redact.swift`, `Verify.swift`, `JPEGExit.swift`, `ImageEncoder.swift`, `Mask/Masker.swift` and `OCR/OCR.swift`, through later commits on the same branch and main changes merged into it. So the KB and second figures may have moved, mostly through the JPEG exit and verification decodes rather than the PDF writer. The separate open gap is Vision OCR time, which was never measured because Vision failed on the host (`docs/measurements/pdf-redact-2026-11.md:12`).

### token-rule-scaling-2026-11.md

Measured at `69ee904` and stated as shipping on `b2ff2fe`, which is an ancestor of current `main`. `Sources/CheapshotPortable/Redaction/Rule.swift` and `Redactor.swift` changed 13 times after the measurement, through origin/main e5a2ec19 on 2026-12-07: `d9ac040d` (#67), `2d9cabf1` (#104), `f65c6071` (#105), `289dca82` (#110), `16911e93` (#117), `d45b3f16` (#119), `2f201d00` (#143), `868d89f5` (#144), `870a5209` (#199), `55092af1` (#203), `170ab690` (#209), `a63fa96d` (#228) and `e5a2ec19` (#229). Many are Cookie, Bearer or IP rules, but several reach the measured path: `170ab690` adds a second SECRET assignment rule (session and sid keys) and sorts matcher spans, `16911e93` widens hits, and `a63fa96d` and `e5a2ec19` add a BANK_ACCT cue read to the SECRET keyword-assignment rule itself (`Sources/CheapshotPortable/Redaction/Rule.swift:326`) and grow `Redactor.swift` by about 230 lines. The report's own note that the keyword-assignment rule is "the one built-in SECRET rule with rescansValues" among 9 SECRET rules (`docs/measurements/token-rule-scaling-2026-11.md:10`) no longer holds: the current tree has 11 SECRET rules and two with `rescansValues: true` (`Rule.swift:327` and `Rule.swift:387`). A rerun still isolates the keyword-assignment rule, because the test takes the first match (`Tests/CheapshotPortableTests/TokenRuleScalingMeasurementTests.swift:73`) and that rule comes first. The linear-scaling finding is plausible to keep, yet the 85 percent share should be rerun against current `main` before it is treated as current.

## Follow-ups

1. Rerun `mask-fence-cost` and compare the +55.0% figure against current `main`, since `Masker.swift` moved 10 times. Command: `CHEAPSHOT_MEASURE_OUT=$PWD/docs/measurements/mask-fence-cost-2026-11.md swift test --filter MaskFenceCostMeasurementTests`.
2. Rerun `token-rule-scaling` and recheck the 85 percent SECRET-rule share against the current scanner and the BANK_ACCT cue read #228 and #229 added to that rule. Command: `CHEAPSHOT_MEASURE_COMMIT=$(git rev-parse --short HEAD) CHEAPSHOT_MEASURE_OUT=$PWD/docs/measurements/token-rule-scaling-2026-11.md swift test --filter TokenRuleScalingMeasurementTests`.
3. Rerun `pdf-redact` on current `main`, and on a host where Vision works, to fill the Vision OCR time the report left open. Command: `CHEAPSHOT_MEASURE_OUT=$PWD/docs/measurements/pdf-redact-2026-11.md swift test --filter PDFRedactMeasurementTests`.
4. Treat `loader-diff` as a historical record. The thumbnail path it compared against was removed by `3f20a598`; a rerun would measure only `ImageLoader.load`, not a diff. Command: `CHEAPSHOT_MEASURE_OUT=$PWD/docs/measurements/loader-diff-2026-11.md swift test --filter LoaderDiffMeasurementTests`.
5. The `mask-fence-cost` trim it proposes is still unimplemented. Any trim must first pass the differential fuzz and the `MaskFenceLayoutTests` leak oracle (`docs/measurements/mask-fence-cost-2026-11.md:33`).
