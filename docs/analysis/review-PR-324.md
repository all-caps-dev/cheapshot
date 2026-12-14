# Review: PR #324 (CHE-760), untested branches in FlatPDFWriter and FlatPDFCheck

## Summary

PR #324 (commit `6f9a6bfc`, merged) adds one file, `docs/analysis/test-gaps-flatpdf.md` (166 lines), and changes no source or test. The file claims 40 untested branches across `Sources/CheapshotPortable/PDF/FlatPDFWriter.swift` and `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift`, one row per branch, and proposes one test per gap. This review is advisory and read-only; it changes only this file.

Scope and stability. The doc states its scope as origin/main `035289cd`. The four files it cites (`FlatPDFWriter.swift`, `FlatPDFCheck.swift`, `FlatPDFWriterTests.swift`, `FlatPDFCheckTests.swift`) did not change between `035289cd` and HEAD `828ae2c4` (`git log 035289cd..HEAD -- <the four files>` is empty), so every line number cited in those four files still points at the same statement. Line numbers in other files the doc cites (such as `MetadataScrubJPEG.swift`) were not checked for drift. The doc's "Covered paths" table and its four-file call-site claim also match the tree: the only other test files that reference `FlatPDFWriter` or `FlatPDFCheck` are `Tests/CheapshotCoreTests/RedactPDFTests.swift`, `RedactPDFGapTests.swift`, `RedactPDFLiveTests.swift` and `PDFRedactMeasurementTests.swift`.

Result. I checked all 41 rows (40 gaps plus C15, which the doc marks as already covered) against the source and both suites. Every row cites the right file:line, and every row but C4 names a branch or input that no existing assertion pins (C4's guard is already pinned by `testIndirectTypeIsCaught`; see the table). Two claims are wrong: W4 describes the frame guard as refusing a payload shorter than `8 + 3 * n`, but the guard is on the segment length, which includes the two length bytes, so the payload threshold is `6 + 3 * n`; and the Summary says the four Core test files exercise only the pass path, but `RedactPDFTests.testWriterAddingInfoIsCaught` drives `FlatPDFCheck.check` to a violation through `RedactPDF.swift:296`. Two more rows are classed differently here: C4 is covered in effect, and C16 is testable, because `streamKind` is `static` and internal (`FlatPDFCheck.swift:331`), so a `@testable` direct call reaches it the same way W1, W2 and the other helper rows are reached. That leaves 38 testable rows (C16 in, C4 out), each with a sound suggested test, and one defensive row, W10, since `pad10` is private. C15 is correctly listed as already covered. No line number or suggested test byte sequence is wrong.

Baseline. Read, not run: no `swift test` ran for this review. At 828ae2c4 the source holds 25 `func test` in `FlatPDFWriterTests.swift` and 39 in `FlatPDFCheckTests.swift`, 64 in all, which matches the doc's baseline count. Whether they pass was not checked; two of them (`testPDFKitRoundTrip`, `testPDFKitReadsTheTableSizes`) need PDFKit, so the suites run only on macOS.

## Findings

### Row check

The table below gives the doc's source citation, the branch or input it claims is untested, and the evidence. "Correct" means the cited line is the claimed branch and no existing test pins it. "Wrong" means a stated fact about the branch is inaccurate. "Covered in effect" means an existing test already pins the guard. "Reclassified: testable" means the doc called the row defensive, but a test can reach it.

| ID | Source | Claim | Verdict | Evidence |
|---|---|---|---|---|
| W1 | `FlatPDFWriter.swift:134` | nil on `FF DA` or `FF D9` before a frame | correct | No test reaches `:134`. The only direct `frameHeader` calls (`FlatPDFWriterTests.swift:201`, `:203`) walk a real JPEG to SOF0 (`FlatPDFWriter.swift:137`); `testJPEGWithoutFrameThrows` (`FlatPDFWriterTests.swift:73`) passes `FF D8 FF D9`, which the scrubber refuses with `missingFrame` (`MetadataScrubJPEG.swift:200`), so `frameHeader` never runs. |
| W2 | `FlatPDFWriter.swift:136` | segment length below 2 or past the data | correct | No fixture has a bad segment length. Through `write` the scrubber refuses it first (`MetadataScrubJPEG.swift:221`, `:223`). No test asserts `FlatPDFWriter.swift:136`. |
| W3 | `FlatPDFWriter.swift:140` | the `length >= 8` half of the frame guard | correct | Only the precision half is pinned, by `testFrameHeaderRefusesPrecisionOtherThanEight` (`FlatPDFWriterTests.swift:198-204`, mutation at `:202-203`). `FlatPDFWriter.swift:140`'s length half is untested. |
| W4 | `FlatPDFWriter.swift:144` | zero width, zero height, or a short frame | wrong wording | `FlatPDFWriter.swift:144` guards `length >= 8 + 3 * n`. `length` includes the two length bytes, so the payload threshold is `6 + 3 * n`, not `8 + 3 * n`. No test pins `:144`; the suggested test reaches it. The scrubber does not check frame dimensions (`MetadataScrubJPEG.swift:420-433`), so the zero-width and zero-height arms are also reachable through `write`; the short-length arm is not, because the scrubber requires `length == 8 + 3 * nf` first (`MetadataScrubJPEG.swift:283`). |
| W5 | `FlatPDFWriter.swift:132` | walk stops on a non-`FF` byte | correct | No test reaches `FlatPDFWriter.swift:132`'s non-`FF` exit. Through `write` the scrubber refuses a non-`FF` marker first (`MetadataScrubJPEG.swift:183`). |
| W6 | `FlatPDFWriter.swift:167` | segment header runs past the data | correct | No test calls `storesRGB` directly. Through `write` the scrubber refuses `FF D8 FF` first (`MetadataScrubJPEG.swift:189`). No test asserts `FlatPDFWriter.swift:167`. |
| W7 | `FlatPDFWriter.swift:172` | segment length below 2 or end past the data | correct | No fixture has a bad segment length. Through `write` the scrubber refuses it first (`MetadataScrubJPEG.swift:221`, `:223`). `FlatPDFWriter.swift:172` is untested. |
| W8 | `FlatPDFWriter.swift:174` | short APP14 or non-Adobe magic | correct | `testRGBStoredJPEGIsRefused` (`FlatPDFWriterTests.swift:154-161`), `testYCbCrAdobeJPEGIsAccepted` (`:163-166`) and `testFillByteDoesNotHideRGBAPP14` (`:175-188`) all use a full 12-byte Adobe payload. No test uses a short or non-Adobe APP14; `FlatPDFWriter.swift:174` is untested. The scrubber accepts such a segment, so the branch is reachable through `write`. |
| W9 | `FlatPDFWriter.swift:179` | walk stops before the scan | correct | No test reaches `FlatPDFWriter.swift:179`. Through `write` the scrubber refuses a non-`FF` marker first (`MetadataScrubJPEG.swift:183`). |
| W10 | `FlatPDFWriter.swift:198` | clamped `pad10` branch | correct | `pad10` is private (`FlatPDFWriter.swift:196`); the `max(0, 10 - s.count)` branch at `:198` needs an 11-digit offset, which means a file over 10 GB. No test can reach it. |
| W11 | `FlatPDFWriter.swift:33`, `:36`, `:37` | three error descriptions | correct | `testErrorTextNumbersPagesFromOne` (`FlatPDFWriterTests.swift:206-211`) pins `:34` and `:35` only. `:33`, `:36` and `:37` have no assertion. |
| C1 | `FlatPDFCheck.swift:178` | startxref word fails the numeric guard | correct | `testFileWithoutXrefOrTrailerIsIncomplete` (`FlatPDFCheckTests.swift:444-455`) removes the keyword but never makes the number non-numeric or over 20 characters. `FlatPDFCheck.swift:178`'s where-guard failure is untested. |
| C2 | `FlatPDFCheck.swift:195` | broken escape as a `Type` value | correct | `testBrokenHexEscapeIsCaught` (`FlatPDFCheckTests.swift:134-141`) puts the broken name after `/Catalog`, so `previous` is not `Type`. `testHexStringsAreNameScanned`'s broken hex string (`:408`) is a hex string, not a name. `FlatPDFCheck.swift:195` is untested. |
| C3 | `FlatPDFCheck.swift:257` | two top-level `/Type` entries | correct | No test has two top-level `/Type` entries in one object. `testNestedTypeDoesNotCountAsThePage` (`FlatPDFCheckTests.swift:433-440`) uses one top-level `/Type` plus a nested dictionary, which `entries` ignores. `FlatPDFCheck.swift:257`'s `t.count == 1` half is untested. |
| C4 | `FlatPDFCheck.swift:257` | non-name `/Type` value | covered in effect | `testIndirectTypeIsCaught` (`FlatPDFCheckTests.swift:259-262`) exercises the same guard with `/Type 7 0 R` and `ownType` returns nil, but the test asserts only `.disallowedType("?")`, not `.incomplete`. The array form is untested. Caveat: the `value.count == 1` clause is redundant, because any value with more than one token starts with a non-name token, so the `.name` pattern rejects it anyway; the suggested array test pins the same nil outcome, not that clause, so it would add no new coverage. |
| C5 | `FlatPDFCheck.swift:354` | non-name key or broken key escape | correct | No existing test inserts a dictionary with a non-name key or a broken key escape; `FlatPDFCheck.swift:354` is untested. |
| C6 | `FlatPDFCheck.swift:358` | unclosed dictionary | correct | Every existing stream dictionary is closed; `FlatPDFCheck.swift:358` is untested. |
| C7 | `FlatPDFCheck.swift:364` | key with no value | correct | No existing test has a key with no value; `FlatPDFCheck.swift:364` is untested. |
| C8 | `FlatPDFCheck.swift:374` | mismatched brackets | correct | No existing test has mismatched brackets in a value; `FlatPDFCheck.swift:374` is untested. |
| C9 | `FlatPDFCheck.swift:380` | unclosed bracket | correct | No existing test has an unclosed bracket in a value; `FlatPDFCheck.swift:380` is untested. |
| C10 | `FlatPDFCheck.swift:381` | value starts with `]` or `>>` | correct | No existing test has a value starting with `]` or `>>`; `FlatPDFCheck.swift:381` is untested. |
| C11 | `FlatPDFCheck.swift:307` | non-digit length word | correct | `testOversizedLengthIsCaught` (`FlatPDFCheckTests.swift:495-502`) pins the length and digit-count halves; `testMissingOrIndirectLengthIsCaught` (`:504-513`) pins the missing, indirect and doubled forms. No test uses `+4` or another non-digit word; `FlatPDFCheck.swift:307`'s digit-only half is untested. |
| C12 | `FlatPDFCheck.swift:311` | CRLF after the `stream` keyword | correct | The writer emits LF and no test edits it to CRLF; `FlatPDFCheck.swift:311`'s CRLF branch is untested. |
| C13 | `FlatPDFCheck.swift:313` | bare CR after the `stream` keyword | correct | No test has a bare CR after the keyword; `FlatPDFCheck.swift:313` is untested. |
| C14 | `FlatPDFCheck.swift:317` | CRLF before `endstream` | correct | The writer's content stream has no end-of-line before `endstream` and its image has LF; no test has CRLF before `endstream`. `FlatPDFCheck.swift:317`'s CRLF branch is untested. |
| C15 | `FlatPDFCheck.swift:320` | already covered | correct | `testOversizedLengthIsCaught` uses `jpegLength - 1` and `jpegLength + 2` (`FlatPDFCheckTests.swift:498`), which pass `:314` and fail the `endstream` compare at `FlatPDFCheck.swift:320`. |
| C16 | `FlatPDFCheck.swift:333` | `streamKind` with an unreadable dictionary | reclassified: testable | `walk` calls `streamBody` first, which requires `entries`, so the `entries == nil` path at `FlatPDFCheck.swift:333` cannot run through `walk`. No test calls `streamKind` directly; it is internal (`FlatPDFCheck.swift:331`), so the suggested `@testable` direct call reaches it. Testable, not defensive. |
| C17 | `FlatPDFCheck.swift:336` | repeated `Filter` or `Type` | correct | No existing test repeats `Filter` or `Type`. `testMissingOrIndirectLengthIsCaught` repeats `Length`, not `Filter` or `Type`. `FlatPDFCheck.swift:336` is untested. Repeated `Subtype` uses the same `only` path. |
| C18 | `FlatPDFCheck.swift:400` | page object with no dictionary | correct | `testPageWithoutMediaBoxIsCaught` (`FlatPDFCheckTests.swift:87-90`) removes the box from a parseable dictionary; `testNestedDictionaryCannotPoseAsTheImage` (`:367-381`) moves it into a nested dictionary. Neither makes `entries` return nil for the page object. `FlatPDFCheck.swift:400` is untested. |
| C19 | `FlatPDFCheck.swift:403` | two `/MediaBox` entries | correct | No existing test has two top-level `/MediaBox` entries. `FlatPDFCheck.swift:403` is untested. |
| C20 | `FlatPDFCheck.swift:413-414` | malformed media-box numbers | correct | `testMediaBoxOutsideRangeIsCaught` (`FlatPDFCheckTests.swift:78-85`) uses `0 0 /Six 792` (a name, so `pdfNumber` is not called) and `0 0 2.5 792` (a valid number refused by the range at `:408`). No test uses `.`, `1.2.3` or a 17-character number; `FlatPDFCheck.swift:413-414`'s three refusal clauses are untested. |
| C21 | `FlatPDFCheck.swift:444` | odd hex nibble count | correct | Every hex string in `testHexStringsAreNameScanned` (`FlatPDFCheckTests.swift:399-415`) has an even nibble count. `FlatPDFCheck.swift:444` is untested. |
| C22 | `FlatPDFCheck.swift:288` | lone `>` as a word | correct | No existing test has a lone `>`; `FlatPDFCheck.swift:288` is untested. |
| C23 | `FlatPDFCheck.swift:291` | `)`, `{` and `}` outside a string | correct | The `)` bytes in `testStringsThatCouldHideObjectsAreCaught` (`FlatPDFCheckTests.swift:320-340`) sit inside literal strings; the content streams in `testInlineImageInContentStreamIsCaught` (`:342-358`) have none. `FlatPDFCheck.swift:291` is untested. |
| C24 | `FlatPDFCheck.swift:139` | single CR after `%%EOF` | correct | `testIncompleteFileIsCaught` (`FlatPDFCheckTests.swift:457-486`) tests `%%EOF\r\n` and `%%EOF` but not `%%EOF\r`; `FlatPDFCheck.swift:139`'s single-CR branch is untested. |
| C25 | `FlatPDFCheck.swift:74` | ten violation descriptions | correct | `testViolationTextNamesNoContent` (`FlatPDFCheckTests.swift:521-529`) pins `forbiddenName`, `badStreamLength` and `disallowedType` only. The ten descriptions at `FlatPDFCheck.swift:74-89` are untested. |
| C26 | `FlatPDFCheck.swift:129` | well-formed hex string in a content stream | correct | `testInlineImageInContentStreamIsCaught` (`FlatPDFCheckTests.swift:342-358`) uses `BI` and a literal string, but no well-formed hex string in a content stream. `FlatPDFCheck.swift:129`'s `.string` pass is untested. |
| W12 | `FlatPDFWriter.swift:191` | zero padding of the decimal part | correct | `testPageSizeTable` (`FlatPDFWriterTests.swift:293-307`) uses 612, 792, 595.276, 841.89, 100.00004 and 3. The fractions are 0, 0, 2760, 8900, 0 and 0, so deleting `FlatPDFWriter.swift:191` leaves all of them green. |
| W13 | `FlatPDFWriter.swift:137` | progressive SOF2 frame | correct | Every fixture is baseline SOF0. No test has a C2 frame; `FlatPDFWriter.swift:137`'s C2 half is untested. |
| C27 | `FlatPDFCheck.swift:129` | `ID` and `EI` without `BI` | correct | `testInlineImageInContentStreamIsCaught` (`FlatPDFCheckTests.swift:342-358`) starts its content with `BI`, so `FlatPDFCheck.swift:129` returns before `ID` and `EI`. No test has `ID` or `EI` alone. |
| C28 | `FlatPDFCheck.swift:208-213` | object left open before `xref` or `trailer` | correct | `testPageWithoutEndobjIsStillChecked` (`FlatPDFCheckTests.swift:267-272`) removes the `endobj` and lets the next `obj` close the object (`FlatPDFCheck.swift:202-207`), not `xref` or `trailer`. `FlatPDFCheck.swift:208-213` is untested. |

### Wrong claims

1. W4, `FlatPDFWriter.swift:144`. The row says the guard refuses "a payload shorter than `8 + 3 * n`". The guard is `length >= 8 + 3 * n`, and `length` is the segment length including the two length bytes. The payload after the length field is `length - 2`, so the refusal condition is a payload shorter than `6 + 3 * n`. Example: a one-component frame with length 11 (payload 9) passes the guard (`11 >= 11`), yet the row's wording would refuse it, since 9 is shorter than 11. The row's Reachability column has the same slip ("2 components in an 11-byte payload"), while its suggested test says "length is 11"; either way a two-component frame fails `length >= 14`, so the suggested test still reaches the branch and the gap is unaffected.

2. Citation gap in the Summary, not a wrong claim: the scrubber-refusal list (`MetadataScrubJPEG.swift:183`, `:200`, `:221`, `:223`, `:260`, `:283`, `:422`) omits `MetadataScrubJPEG.swift:189`, which is where the scrubber refuses W6's `FF D8 FF` input (`guard m < b.count`) before `storesRGB` sees it. The claim that the scrubber refuses these inputs first is true; the line list is incomplete.

3. Summary, "each uses `FlatPDFWriter.write` on valid pages or `FlatPDFCheck.check` on the writer's own output, so they exercise only the pass path". Wrong for `FlatPDFCheck`: `RedactPDFTests.testWriterAddingInfoIsCaught` (`RedactPDFTests.swift:509-521`) swaps in a writer that appends an object holding `/Info` after `FlatPDFWriter.write`, and `Redact` runs `FlatPDFCheck.check` on those bytes (`RedactPDF.swift:296`), which reports a violation; the test asserts the `.check` failure. The forbidden-name path it reaches is already pinned in `FlatPDFCheckTests`, so the claim that these files cover none of the gap rows still holds.

No other claim is wrong. Every row's line citation matches the statement it names, and every suggested test reaches the branch it targets.

## Test coverage

The tests that reach `FlatPDFWriter` and `FlatPDFCheck` are named below. All line numbers are against HEAD `828ae2c4`; none of the cited files changed up to origin/main `9121531e`.

### `Tests/CheapshotPortableTests/FlatPDFWriterTests.swift` (25 tests)

Every test in this file calls `FlatPDFWriter.write` except two: `testFrameHeaderRefusesPrecisionOtherThanEight` calls `FlatPDFWriter.frameHeader` directly at `:201` and `:203` instead, and `testErrorTextNumbersPagesFromOne` only reads `WriteError.description` at `:207-210`. `testICCProfileIsNotCopiedIntoThePDF` also runs `FlatPDFCheck.check` on the output (`:239`).

- Refusals: `testEmptyDocumentThrows`, `testNotJPEGThrows`, `testJPEGWithoutFrameThrows`, `testBadSecondPageRefusesWholeDocument`, `testInvalidPageSizeThrows`, `testFourComponentJPEGIsRefused`, `testRGBComponentIDsAreRefused`, `testRGBStoredJPEGIsRefused`.
- Frame and colour: `testGreyJPEGIsDeviceGray`, `testYCbCrAdobeJPEGIsAccepted`, `testFillByteDoesNotHideRGBAPP14`, `testFillByteBeforeYCbCrIsAccepted`, `testFrameHeaderRefusesPrecisionOtherThanEight`.
- Metadata: `testInputMetadataIsStripped`, `testICCProfileIsNotCopiedIntoThePDF`, `testEmbeddedImageIsTheScrubbedJPEG`.
- Structure: `testDeterministic`, `testTwoPageFixtureIsByteIdentical`, `testOnlyAllowedObjects`, `testForbiddenNamesAbsent`, `testPageSizeTable`, `testImageDictionaryComesFromFrameHeader`, `testXrefOffsetsPointAtObjects`.
- Round trip: `testPDFKitRoundTrip`.
- Description: `testErrorTextNumbersPagesFromOne`.

### `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` (39 tests)

Every test in this file calls `FlatPDFCheck.check` except `testPDFKitReadsTheTableSizes` (`:93-100`), which only opens the writer's output in PDFKit; none calls a check helper directly. The fixture helper `onePage` (`:20-22`) calls `FlatPDFWriter.write`, so most tests here also reach the writer's pass path.

- Pass path: `testWriterOutputPasses`, `testCheckedInFixturePasses`, `testPageSizeTablePasses`, `testPDFKitReadsTheTableSizes`.
- Not PDF: `testNotPDF`.
- Media box: `testMediaBoxOutsideRangeIsCaught`, `testPageWithoutMediaBoxIsCaught`, `testNestedDictionaryCannotPoseAsTheImage`, `testPageWithoutEndobjIsStillChecked`.
- Forbidden names: `testInfoDictionaryIsCaught`, `testEveryForbiddenNameIsCaught`, `testHexEscapedNamesAreDecoded`, `testBrokenHexEscapeIsCaught`, `testNamesAreMatchedWhole`, `testForbiddenNameInsideAStringOrCommentIsStillCaught`, `testForbiddenNameInAnUnfilteredStreamIsCaught`, `testEncryptIsForbidden`, `testOutlineActionIsCaught`, `testHexStringsAreNameScanned`.
- Types and subtypes: `testObjectStreamIsRefused`, `testTypeOutsideTheWritersListIsCaught`, `testSubtypeOtherThanImageIsCaught`, `testIndirectTypeIsCaught`, `testNestedTypeDoesNotCountAsThePage`.
- Streams: `testNameBytesInsideImageDataAreSkipped`, `testImageBodyMustBeAJPEGWithNoMetadata`, `testImageBodyThatIsNotAJPEGIsScanned`, `testSecondStreamInOneObjectIsCaught`, `testNameScanAfterABadLengthIsLinear`, `testFilterOtherThanDCTOnImageIsCaught`, `testStreamWithASecondDictionaryIsFiltered`, `testOversizedLengthIsCaught`, `testMissingOrIndirectLengthIsCaught`, `testTruncatedFileIsCaught`.
- Strings and inline images: `testStringsThatCouldHideObjectsAreCaught`, `testInlineImageInContentStreamIsCaught`.
- Incompleteness: `testFileWithoutXrefOrTrailerIsIncomplete`, `testIncompleteFileIsCaught`.
- Violation text: `testViolationTextNamesNoContent`.

### Other files

- `Tests/CheapshotCoreTests/RedactPDFTests.swift`: `testWriterAddingInfoIsCaught` calls `FlatPDFWriter.write` at `:514`; `testWriterKeepingAnAnnotationIsCaught` calls it at `:530`. Both write valid pages; the first appends an Info dictionary after the write and the check catches it.
- `Tests/CheapshotCoreTests/RedactPDFGapTests.swift`: `testReadBackRefusals` calls `FlatPDFWriter.write` at `:197` on a valid page.
- `Tests/CheapshotCoreTests/RedactPDFLiveTests.swift`: `FlatPDFCheck.check` at `:34` and `:77`, on the writer's own output.
- `Tests/CheapshotCoreTests/PDFRedactMeasurementTests.swift`: `FlatPDFCheck.check` at `:176`, on the writer's own output.

All four reach the writer's pass path only. For the checker, `testWriterAddingInfoIsCaught` also reaches a violation through `RedactPDF.swift:296` (wrong claim 3 above); the rest see only the pass path. No test calls `storesRGB`, `number`, `pad10`, `streamKind`, `walk`, `ownType`, `entries`, `valueEnd`, `pdfNumber`, `contentViolation` or `endsWithEOF` directly; `frameHeader` is the only helper called directly.

## Verdict

Advisory and read-only. The doc's gap list mostly stands: of its 40 gaps, 38 are testable (C16 included), W10 is defensive, and C4 is covered in effect; C15 is correctly marked as already covered. Two claims are wrong: W4's "payload shorter than `8 + 3 * n`" (the guard is on the segment length, so the payload threshold is `6 + 3 * n`), and the Summary's "only the pass path" for the Core tests, one of which drives `FlatPDFCheck.check` to a violation. The Summary's scrubber-refusal list also omits `MetadataScrubJPEG.swift:189` for W6's `FF D8 FF` input, but the claim that the scrubber refuses it first is true. Neither affects the suggested tests; the C4 and C16 reclassifications above do.

Recommendation: file the 38 testable rows as one follow-up card, using the doc's "Suggested tests" table as the work list, with C16 included and C4 dropped. No source or test change is needed for this review. If the follow-up card edits the doc's wording, change W4's "payload shorter than `8 + 3 * n`" to "segment length shorter than `8 + 3 * n`" (or "payload shorter than `6 + 3 * n`"), add `MetadataScrubJPEG.swift:189` to the Summary's list, and say that `testWriterAddingInfoIsCaught` reaches a checker violation.
