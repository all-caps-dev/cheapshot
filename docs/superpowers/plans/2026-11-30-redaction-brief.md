# Redaction gaps: brief for three PRs

Planning brief, 2026-11-30. Card text only, from the project board. Base: main at 2b15cbe. Three PRs, one per item. Any redaction change must fail closed: nothing may become less strict, proven by a differential test against the previous behaviour (see `Tests/CheapshotCoreTests/MaskDifferentialTests.swift` and `Tests/CheapshotPortableTests/CookieChainDifferentialTests.swift`).

## 1. Tiled OCR so small text on large captures is read (CHE-133, CHE-203)

**Problem.** Vision's accurate pass silently drops or garbles small text on large images, and `OCR.shouldRetry` only cross-checks the fast probe when the pass took 3 s or more. Measured before the stopgap (accurate vs fast line counts): 2880x5800 retina page (82 vs 140), 1440x4840 page with 15 px body (26 vs 239), 1440x9640 (29 vs 476), 1920x1080 Menlo 13 px (31 vs 52). Text that is not read is not redacted. The same reads feed `cheapshot mask`.

**Stopgap already proposed.** Refuse as `unread` when the accurate checked count is under 0.85 of the fast count, cold or not. Fails closed, but large full-page captures are refused (exit 3) instead of redacted.

**Done when.** First scan and Verify OCR run in native-scale overlapping tiles (boxes mapped back to image coordinates, de-duplicated across tile seams); the four fixtures above are masked; the 0.85 stopgap is relaxed or kept as a second guard; `mask` uses the same path.

**Open design questions (CHE-203).**
1. A design with 192 px overlap keeps a line whole only across horizontal seams. A vertical seam can split a keyword from its value, so the value can print unredacted. This must be answered before tiling is built.
2. Today, small text on large captures can be left unmasked with no refusal: the blank guard refuses only empty reads (`Masker.swift` ~649-651) and a fast short first pass is never re-checked (`OCR.swift` ~147-170).
3. Every tiled read crosses the 3 s cold threshold and triggers the probe pass (`OCR.swift` ~117, ~168).

## 2. Retry empty OCR passes (CHE-34, CHE-64)

May already be done on main; check before building.

- **CHE-34.** Retry any cold empty first OCR pass regardless of the screenshot classifier. Acceptance: a 1200x150 strip and a terminal-over-wallpaper fixture that read empty cold report `retried` true; fast warm reads unchanged. Files: `Sources/CheapshotCore/OCR/OCR.swift`, `Tests/CheapshotCoreTests/OCRGeometryTests.swift`.
- **CHE-64.** Masker on checked OCR: re-run the round when every pass is empty. Acceptance: a blank-OCR fixture writes no copy and no allow entry. Files: `Sources/CheapshotCore/Mask/Masker.swift`, `Tests/CheapshotCLITests/MaskTests.swift`.

## 3. JPEG scan data is a free channel at the encoder exit (CHE-145)

**Problem.** `ImageEncoder.encode`'s JPEG exit passes arbitrary bytes inside the entropy-coded scan data. `MetadataScrubJPEG` skips from the start of a scan to the next marker (`Sources/CheapshotPortable/Redact/MetadataScrubJPEG.swift` ~268-283). The exit does not decode at all (`ImageEncoder.swift` ~103-107; `ImageMetadata.swift` ~113, where `CGImageSourceCreateImageAtIndex` does not decode). This is documented as a known limit (`MetadataScrubJPEG.swift` ~83-87). PNG gets a full rebuild at the exit; JPEG has no equivalent.

**Evidence.** 5,900 text bytes inserted before EOI in real encoder output came back verbatim through the public `encode()` (7,173 bytes returned; the clean file is 1,273), with decoded pixels identical to the clean file. A file holding clean headers, then only text as "scan data", then EOI, is returned too: a JPEG with no picture passes the exit.

**Fix options.**
1. Decode the encoded JPEG at the exit and require the decode to match the approved canvas within the quality tolerance; bound the scan size by the decoded image (re-encode and compare lengths, or walk the Huffman stream to the last MCU and refuse trailing bytes before EOI). The strict form parses the scan with the file's DHT tables, requires exactly the MCU count implied by SOF, and allows only padding 1-bits to the byte boundary, plus RST markers in order when DRI is set.
2. Re-encode at the exit with a deterministic encoder whose output is checked byte for byte.

The preferred direction is a JPEG re-encode at the exit.

## What the plan should give

For each PR, worst leak first: files to change, the design (for tiling, an explicit answer to question 1), the failing tests to write first, the differential test that proves nothing got less strict, risks, and how it fails closed.
