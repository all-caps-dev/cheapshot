# Advisory review: PR #154, FlatPDFWriter (CHE-54)

Reviewed commit: `c549675c2ad0c2ceb8693cac4db643edb362282f`, "Add FlatPDFWriter: image-only PDF, one scrubbed JPEG per page (CHE-54) (#154)", 2026-12-03.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the commit and the tree at `e6b98f94`, two commits behind origin/main `566127e3`; neither later commit touches the files cited here except `CHANGELOG.md`. `git diff c549675 e6b98f94` is empty for `Sources/CheapshotPortable/PDF/FlatPDFWriter.swift` and `Tests/CheapshotPortableTests/FlatPDFWriterTests.swift`, so the writer and its tests are the same at both commits. `Sources/CheapshotPortable/Redact/MetadataScrubJPEG.swift` gained `strip(_:keepingICC:)` after the commit (CHE-183, CHE-200); the line numbers below for that file are from the current tree. `CHANGELOG.md:29` is the line at `c549675`; on origin/main `566127e3` the entry is `CHANGELOG.md:33`. This is a static read: no build or test was run for it.

## Summary

PR #154 adds `Sources/CheapshotPortable/PDF/FlatPDFWriter.swift` (197 lines) and `Tests/CheapshotPortableTests/FlatPDFWriterTests.swift` (360 lines), plus a two-page golden PDF (`Tests/CheapshotPortableTests/Golden/pdf/flat-two-page.pdf`), a `.gitattributes` rule that keeps the PDF binary (`.gitattributes:5`), a CHANGELOG entry (`CHANGELOG.md:29`) and a suite floor (`scripts/test-floors/redact-portable/FlatPDFWriterTests:2`; at the commit, `scripts/check-redact-portable-tests.sh:19-22`).

The writer builds an image-only PDF: a catalog, a page tree, and per page a page object, a one-line content stream and one DCTDecode image XObject, then a classic xref and trailer (`FlatPDFWriter.swift:83-117`). Every page JPEG goes through `MetadataScrubJPEG.strip` (`FlatPDFWriter.swift:54`), the frame header is read and checked (`FlatPDFWriter.swift:57-66`), page sides are checked against 3 to 14,400 points (`FlatPDFWriter.swift:20, 50-52`), and every page is checked before a byte is written (`FlatPDFWriter.swift:47-68`). Nothing calls it yet (`CHANGELOG.md:29`).

Overall the structure is sound. The fail-closed posture holds: a bad JPEG, a bad page size, a CMYK JPEG or an RGB-stored JPEG refuses the whole document before output (`FlatPDFWriter.swift:47-68`), and the tests pin that (`FlatPDFWriterTests.swift:46-87, 108-147`). The xref offsets, object numbering, stream lengths and trailer are correct, and the deterministic and PDFKit round-trip tests pin the output (`FlatPDFWriterTests.swift:221-240, 283-303, 308-323`). `FlatPDFCheckTests.testWriterOutputPasses` also checks the writer's output against the allowlist checker (`Tests/CheapshotPortableTests/FlatPDFCheckTests.swift:45-49`).

The main behaviour gap is the ICC APP2 that `strip` keeps: it lands in the PDF, the writer's "no metadata" claim is slightly overstated, and a Display P3 profile is ignored by the viewer while the image is labelled DeviceRGB, so colours shift. That is a policy decision, not a structural defect. The test gaps are mostly fixtures that would exercise the paths that decision affects.

## Correctness risks

1. **The ICC APP2 that `strip` keeps lands in the PDF, and a non-sRGB profile is ignored.** `FlatPDFWriter.write` calls plain `MetadataScrubJPEG.strip` (`FlatPDFWriter.swift:54`), which keeps one whole ICC profile (`MetadataScrubJPEG.swift:56-58`; the current tree also offers `strip(_:keepingICC: false)` at `MetadataScrubJPEG.swift:69-71`). The scrubbed bytes are embedded as-is (`FlatPDFWriter.swift:107`), so the profile is in the PDF's image stream. The scrubber checks only the profile's declared size and "acsp" (`MetadataScrubJPEG.swift:389-400`), not its colour space, so up to 8,192 bytes of profile data, including its text tags, are a free channel that lands in the PDF. The writer's header says "no /Info, /Metadata, /ID ... so the PDF has no text layer and no metadata" (`FlatPDFWriter.swift:4-5`) and "a JPEG the scrubber does not fully understand is refused" (`FlatPDFWriter.swift:8-11`); the CHANGELOG repeats the "no metadata" claim (`CHANGELOG.md:29`). Both are overstated: the PDF objects carry no metadata, but the image stream can carry the ICC. Worse, the writer labels the image DeviceRGB or DeviceGray from the component count (`FlatPDFWriter.swift:104-106`), while a Display P3 JPEG (3 components, ICC profile, no APP14, or APP14 transform 1) passes `storesRGB` (`FlatPDFWriter.swift:155-177`) and is labelled DeviceRGB. The viewer ignores the P3 profile inside the DCT stream and shows P3 samples as sRGB, so colours shift. The scrubber's own comment says ImageIO writes a profile into gray and Display P3 encodes (`MetadataScrubJPEG.swift:60-68`). Severity: wrong colours for P3 input, and metadata survives; the structural side still fails closed.

2. **`storesRGB` stops at the first SOS, so an APP14 after a scan is invisible.** The walk returns false when it reaches the first SOS (`FlatPDFWriter.swift:166`). The scrubber's walk carries on after a scan and drops an APPn wherever it sits (`MetadataScrubJPEG.swift:229-230, 248-260`), so a progressive JPEG whose only Adobe APP14 sits after the first scan is accepted as YCbCr. In practice this is close to moot: a decoder such as libjpeg fixes the colour transform from the markers it has read when it reaches the first SOS, so an APP14 placed after it does not change how the image decodes either, and an encoder writes APP14 before the frame. Documenting the limitation is enough. Severity: negligible.

3. **A zero-dimension frame is refused as `.missingFrame`, not as a size fault.** `frameHeader` returns nil when width or height is 0 (`FlatPDFWriter.swift:141`), and `write` maps any nil to `.badJPEG(page: index, .missingFrame)` (`FlatPDFWriter.swift:57`). The scrubber does not check dimensions (`frameComponentIDs` checks precision, Nf, sampling and Tq only, `MetadataScrubJPEG.swift:406-417`), so a JPEG with a valid SOF and width 0 passes `strip` and is refused here. The refusal is safe, but the error text says "no frame header" when there is one. Severity: low, diagnostics only.

4. **The xref offsets are correct, but `pad10` does not cap at 10 digits.** `pad10` pads to 10 but returns a longer string when the offset has more than 10 digits (`FlatPDFWriter.swift:193-196`), which would make the 20-byte xref entry longer and shift the table (`FlatPDFWriter.swift:115`). A `Data` smaller than 10,000,000,000 bytes cannot reach that; it is a theoretical bound, not a live fault. Severity: negligible.

5. **`storesRGB` treats an unparseable walk as refuse, which is fail-closed.** The final `return true` (`FlatPDFWriter.swift:176`) and the two guards (`FlatPDFWriter.swift:164, 169`) mean a walk that cannot reach the scan refuses the page. For a JPEG that `strip` accepted, the walk should always reach the scan, so this is unreachable today; it is the right default if the scrubber's grammar changes. Severity: none, a note.

6. **The page size range is a hard refusal, not a clamp.** `number` returns nil outside 3 to 14,400 points (`FlatPDFWriter.swift:185`), and `write` throws `.invalidPageSize` (`FlatPDFWriter.swift:50-52`). ISO 32000-1 Annex C.2 lists that range as an implementation limit, not a validity rule, so a caller with a 0.5-point page gets a refusal rather than a clamp. That is conservative and matches the writer's stated contract (`FlatPDFWriter.swift:42-43`). Severity: none, a design choice.

7. **The output is deterministic and the xref is right; no offset bug found.** I checked the object numbering (`FlatPDFWriter.swift:86`), the offset capture (`FlatPDFWriter.swift:75-80`), the 20-byte entries (`FlatPDFWriter.swift:113-115`) and the trailer (`FlatPDFWriter.swift:116`) against the test's byte slicing (`FlatPDFWriterTests.swift:283-303`) and found no path that writes a wrong offset for the page counts the writer accepts. Severity: none.

## Test gaps

1. **No ICC APP2 fixture.** The writer tests use ImageIO JPEGs with JFIF, Exif, Photoshop and no APP2 (`FlatPDFWriterTests.swift:16-22`), so `strip`'s keepingICC path (`MetadataScrubJPEG.swift:56-58`) is never exercised and the risk 1 embedding is untested. A Display P3 or gray-with-profile JPEG would show whether the profile lands in the PDF and whether the colour is right.

2. **No progressive (SOF2) JPEG.** `frameHeader` accepts SOF2 (`FlatPDFWriter.swift:134`), but every fixture is baseline SOF0 (`FlatPDFWriterTests.swift:16-22`), so the SOF2 branch and PDFKit's progressive decode are untested.

3. **No zero-dimension frame.** `testJPEGWithoutFrameThrows` uses `FF D8 FF D9` (`FlatPDFWriterTests.swift:59-66`), so the width-or-height-zero path (`FlatPDFWriter.swift:141`) and its `.missingFrame` mapping (`FlatPDFWriter.swift:57`) have no test.

4. **No 2-component JPEG.** `testFourComponentJPEGIsRefused` covers 4 (`FlatPDFWriterTests.swift:108-115`) and `testGreyJPEGIsDeviceGray` covers 1 (`FlatPDFWriterTests.swift:126-131`), but the 2-component refusal (`FlatPDFWriter.swift:58-61`) is untested.

5. **No 3-page document.** `testOnlyAllowedObjects` and `testXrefOffsetsPointAtObjects` use two pages (`FlatPDFWriterTests.swift:242-252, 283-303`), so the object numbering for a third page (`FlatPDFWriter.swift:86`) is only exercised at indices 0 and 1.

6. **No 14,400-point boundary.** `testPageSizeTable` uses 3 as a height (`FlatPDFWriterTests.swift:262-276`) but not 14,400, so the top of `pageSideRange` (`FlatPDFWriter.swift:20`) is untested.

7. **No APP14 after the frame header.** `testRGBStoredJPEGIsRefused` inserts the APP14 after APP0 (`FlatPDFWriterTests.swift:133-147`), so an APP14 between the SOF and the SOS, a segment order the scrubber allows, is untested.

8. **No multi-fill-byte run.** `withFillByte` inserts one FF (`FlatPDFWriterTests.swift:155-159`), so a run of two or more (`FlatPDFWriter.swift:162-163`) is untested.

9. **No test for the two colour-refusal descriptions.** `testErrorTextNumbersPagesFromOne` covers `.invalidPageSize` and `.badJPEG` (`FlatPDFWriterTests.swift:192-199`), but `.unsupportedComponents` and `.unsupportedColourTransform` (`FlatPDFWriter.swift:36-37`) have no text test.

10. **No test for the fixture regeneration path.** `testTwoPageFixtureIsByteIdentical` writes and fails under `CHEAPSHOT_WRITE_FIXTURES=1` (`FlatPDFWriterTests.swift:229-240`), but nothing runs that path in CI.

## Follow-ups

1. **Decide the ICC policy before wiring the writer.** Either call `strip(_:keepingICC: false)` (`MetadataScrubJPEG.swift:69-71`) so no APP2 reaches the PDF, or parse the profile's colour space and refuse anything but sRGB or linear gray, or embed it as an ICCBased colour space. Dropping the profile costs colour fidelity on viewers that honour it; refusing non-sRGB costs a P3 canvas; embedding is the largest change and needs the checker's allowlist to accept an ICCBased stream. Then fix the header's "no metadata" and "does not fully understand" claims (`FlatPDFWriter.swift:4-5, 8-11`) and the CHANGELOG line (`CHANGELOG.md:29` at the commit, `:33` on main).

2. **Add the missing fixtures and tests** listed above: ICC APP2, progressive SOF2, zero-dimension frame, 2-component JPEG, a 3-page document, the 14,400 boundary, an APP14 after the SOF, and a multi-fill-byte run. They are cheap and they pin the walk off macOS, where the ImageIO corpus does not run.

3. **Make the zero-dimension refusal its own error**, for example `.invalidFrameSize(page:)`, so the text does not say "no frame header" when there is one (`FlatPDFWriter.swift:57, 141`).

4. **Decide whether to accept 4-component CMYK.** The writer refuses it (`FlatPDFWriter.swift:58-61`) because the scrubber drops the Adobe APP14 and a viewer would print inverted. The alternative is to write `/ColorSpace /DeviceCMYK` and keep the transform knowledge; that is a larger change and not needed for the current canvas.

5. **Document the APP14-after-scan limitation in `storesRGB`** (`FlatPDFWriter.swift:166`). Decoders settle the colour transform before the first scan, so walking further would not change what a viewer shows.

6. **Cap `pad10` at 10 digits or assert the file size** (`FlatPDFWriter.swift:193-196`). A `Data` smaller than 10,000,000,000 bytes cannot break the 20-byte entry, but a guard makes the bound explicit.

7. **Keep the suite floor in step with the test split.** The floor file says 24 on macOS and 23 portable (`scripts/test-floors/redact-portable/FlatPDFWriterTests:1-2`), and the count matches today (23 portable plus the PDFKit-gated round trip at `FlatPDFWriterTests.swift:308`). A new portable test needs the floor raised; a new PDFKit-gated test needs it left alone.

## Verdict

sound with follow-ups.

The structure, offsets, stream lengths, refusals and determinism are sound, and the fail-closed posture holds: no partial document is possible, and no bad input the writer accepts produces a structurally wrong PDF. The follow-ups are the ICC and colour policy, the missing fixtures, and two small diagnostics. None of them is a structural defect that lets bad input through today. The ICC policy should be decided before the writer is wired in, because a Display P3 JPEG is accepted and its profile is ignored, so the colours are wrong even though the file is valid.
