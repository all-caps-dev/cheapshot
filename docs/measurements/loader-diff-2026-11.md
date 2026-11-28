# Loader diff measurement, 2026-11

- macOS: Version 27.2.1 (Build 26B131)
- Git commit (HEAD when measured): a535c36
- Rerun: CHEAPSHOT_MEASURE_OUT=$PWD/docs/measurements/loader-diff-2026-11.md swift test --filter LoaderDiffMeasurementTests
- Compared: `ImageLoader.load(path:)` against the thumbnail-with-transform decode the mask loader used before CHE-65.
- Test: Tests/CheapshotCoreTests/LoaderDiffMeasurementTests.swift
- Fixture: 64x48 synthetic picture, red block top-left, green block top-right, blue gradient along the bottom. Stored pixels are pre-transformed so every file displays the same upright picture.
- Formats: PNG, JPEG (quality 0.95), HEIC, plus a greyscale HEIC control. EXIF orientations 1 to 8.

## Table

| Format | EXIF | ImageLoader size | thumbnail path size | ImageLoader upright match | thumbnail path upright match | ImageLoader top-left red | thumbnail path top-left red | max abs channel diff | mean abs channel diff | Note |
|---|---|---|---|---|---|---|---|---|---|---|
| PNG | 1 | 64x48 | 64x48 | yes | yes | yes | yes | 0 | 0.00 |  |
| PNG | 2 | 64x48 | 64x48 | yes | yes | yes | yes | 0 | 0.00 |  |
| PNG | 3 | 64x48 | 64x48 | yes | yes | yes | yes | 0 | 0.00 |  |
| PNG | 4 | 64x48 | 64x48 | yes | yes | yes | yes | 0 | 0.00 |  |
| PNG | 5 | 64x48 | 64x48 | yes | yes | yes | yes | 0 | 0.00 |  |
| PNG | 6 | 64x48 | 64x48 | yes | yes | yes | yes | 0 | 0.00 |  |
| PNG | 7 | 64x48 | 64x48 | yes | yes | yes | yes | 0 | 0.00 |  |
| PNG | 8 | 64x48 | 64x48 | yes | yes | yes | yes | 0 | 0.00 |  |
| JPEG | 1 | 64x48 | 64x48 | yes | yes | yes | yes | 0 | 0.00 |  |
| JPEG | 2 | 64x48 | 64x48 | yes | yes | yes | yes | 0 | 0.00 |  |
| JPEG | 3 | 64x48 | 64x48 | yes | yes | yes | yes | 0 | 0.00 |  |
| JPEG | 4 | 64x48 | 64x48 | yes | yes | yes | yes | 0 | 0.00 |  |
| JPEG | 5 | 64x48 | 64x48 | yes | yes | yes | yes | 0 | 0.00 |  |
| JPEG | 6 | 64x48 | 64x48 | yes | yes | yes | yes | 0 | 0.00 |  |
| JPEG | 7 | 64x48 | 64x48 | yes | yes | yes | yes | 0 | 0.00 |  |
| JPEG | 8 | 64x48 | 64x48 | yes | yes | yes | yes | 0 | 0.00 |  |
| HEIC | 1 | 64x48 | 64x48 | yes | yes | yes | yes | 0 | 0.00 |  |
| HEIC | 2 | 64x48 | 64x48 | yes | yes | yes | yes | 76 | 0.83 |  |
| HEIC | 3 | 64x48 | 64x48 | yes | yes | yes | yes | 114 | 2.17 |  |
| HEIC | 4 | 64x48 | 64x48 | yes | yes | yes | yes | 94 | 1.42 |  |
| HEIC | 5 | 64x48 | 64x48 | yes | yes | yes | yes | 0 | 0.00 |  |
| HEIC | 6 | 64x48 | 64x48 | yes | yes | yes | yes | 76 | 0.81 |  |
| HEIC | 7 | 64x48 | 64x48 | yes | yes | yes | yes | 114 | 2.18 |  |
| HEIC | 8 | 64x48 | 64x48 | yes | yes | yes | yes | 94 | 1.42 |  |
| HEIC grey | 1 | 64x48 | 64x48 | yes | yes | n/a | n/a | 0 | 0.00 | grey control |
| HEIC grey | 2 | 64x48 | 64x48 | yes | yes | n/a | n/a | 0 | 0.00 | grey control |
| HEIC grey | 3 | 64x48 | 64x48 | yes | yes | n/a | n/a | 0 | 0.00 | grey control |
| HEIC grey | 4 | 64x48 | 64x48 | yes | yes | n/a | n/a | 0 | 0.00 | grey control |
| HEIC grey | 5 | 64x48 | 64x48 | yes | yes | n/a | n/a | 0 | 0.00 | grey control |
| HEIC grey | 6 | 64x48 | 64x48 | yes | yes | n/a | n/a | 0 | 0.00 | grey control |
| HEIC grey | 7 | 64x48 | 64x48 | yes | yes | n/a | n/a | 0 | 0.00 | grey control |
| HEIC grey | 8 | 64x48 | 64x48 | yes | yes | n/a | n/a | 0 | 0.00 | grey control |

## Reading

The two decode paths were run over the same 32 files, 8 of them a greyscale HEIC control. Across every comparable row the largest per-channel difference was 114. PNG and JPEG agreed exactly in every orientation. HEIC orientation 1 also agreed exactly. On rotated HEIC the largest max channel difference was 114, so the note's 141-per-channel figure is not reproduced as an observed maximum on this Mac. The table records sizes, upright-size matches, the top-left-red check and the per-channel difference for each file.

## Explanation (an inference from this table, not from decoder source)

Orientation 1 is equal by construction: for an upright file the thumbnail path makes the same plain decode. On rotated HEIC the difference follows the number of reversed axes: none (orientations 1 and 5) gives 0, one (2, 4, 6, 8) gives the middle values, both (3 and 7) gives the largest. Orientation 5 is a transpose: it swaps the axes and reverses neither. The greyscale control agrees exactly in all 8 orientations, so the difference is in chroma, not luma. Reading: the thumbnail path appears to apply the orientation before chroma upsampling and the full decode after it; the two orders agree for a transpose and not for a mirror or a half turn, because 4:2:0 chroma sample positions are not mirror-symmetric. Luma is the same on both paths, so text shape is the same. The earlier note's 141 per channel is a fixture-dependent figure (the contrast at a colour edge), not a bound, and the maximum here does not contradict it.

Mean differences are over RGBA8 samples, alpha included; alpha is opaque in both decodes.
