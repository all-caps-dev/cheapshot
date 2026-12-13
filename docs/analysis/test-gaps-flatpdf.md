# CHE-760: untested branches in FlatPDFWriter and FlatPDFCheck

## Summary

Scope: current tree origin/main 035289cd. Card CHE-760, advisory and read-only.
Sources: `Sources/CheapshotPortable/PDF/FlatPDFWriter.swift` and
`Sources/CheapshotPortable/PDF/FlatPDFCheck.swift`, read in full against the two test files read
in full: `Tests/CheapshotPortableTests/FlatPDFWriterTests.swift` and
`Tests/CheapshotPortableTests/FlatPDFCheckTests.swift`. The review also searched the rest of
`Tests/` for tests that already exercise a claimed gap. Four other files call this code:
`RedactPDFTests.swift`, `RedactPDFGapTests.swift`, `RedactPDFLiveTests.swift` and
`PDFRedactMeasurementTests.swift`; each uses `FlatPDFWriter.write` on valid pages or
`FlatPDFCheck.check` on the writer's own output, so they exercise only the pass path and cover
none of the rows below. No source or test file changed. The gaps come from reading every
conditional and error path against the assertions; the two suites were run once as a baseline
and are green (see "Baseline").

40 gap rows: 38 testable with the helpers already in the two test files, 2 defensive (a private
helper reachable only with a ten-gigabyte file, and one branch the structure walk cannot reach
but a direct call can). C15 was listed as a gap in the first draft but is already covered (see
its row). W1 to W3, W5 to W7 and W9 are testable only by calling the helper directly: through
`write()` the metadata scrubber refuses those inputs first (`MetadataScrubJPEG.swift:183`,
`:200`, `:221`, `:223`, `:260`, `:283`, and the precision check in `frameComponentIDs` at
`:422`), so they are defence in depth, like C16.

The highest-value gaps are the fail-closed refusals a hand-edited or hostile PDF can reach before
any page is published, plus one silent writer change: a stream length that is not a number
(`FlatPDFCheck.swift:307`), a startxref value that is not a number, which silently drops the
finished-file tail (`FlatPDFCheck.swift:178`), an object left open when `xref` or `trailer`
comes next, whose own `/Type` would otherwise be lost (`FlatPDFCheck.swift:208-213`), and the writer's zero padding of page-size decimals
(`FlatPDFWriter.swift:191`), which no test sees. None of these is a redaction hole today: every
gap either fails closed already on its reachable side, or is a refusal branch whose pass side is
pinned by an existing test. Separately, by design and stated at `FlatPDFCheck.swift:42-44`, the
checker is a denylist: a well-formed hex string under a key not on the list, or an extra
unfiltered stream, passes, and tests pin both as passing (`FlatPDFCheckTests.swift:338-339`,
`:427-428`). This card writes no test; the "Suggested tests" section is the work list for a
follow-up card.

Fixture note: no new fixture below needs a fake secret. Any that does must assemble it from
parts joined with the join marker `\u{27E6}\u{27E7}` and remove the marker at runtime, as the
existing tests do. No whole secret-shaped string goes into a file.

Baseline: `swift test --filter 'FlatPDFWriterTests|FlatPDFCheckTests'` ran both suites on this
tree; both passed. The gap list was built from reading, not from coverage instrumentation.

## Covered paths

| Area | Covered behaviour | Existing tests |
|---|---|---|
| `FlatPDFWriter.write` refusals | Empty list, page side outside the range (both sides, NaN, infinity), scrubber refusal, no frame header, 4 components, RGB component ids, RGB APP14 transform 0, fill byte before APP14, fill byte before YCbCr | `testEmptyDocumentThrows`, `testNotJPEGThrows`, `testJPEGWithoutFrameThrows`, `testBadSecondPageRefusesWholeDocument`, `testInvalidPageSizeThrows`, `testFourComponentJPEGIsRefused`, `testRGBComponentIDsAreRefused`, `testRGBStoredJPEGIsRefused`, `testFillByteDoesNotHideRGBAPP14`, `testFillByteBeforeYCbCrIsAccepted` |
| `frameHeader` success path | Frame read from a real JPEG after walking APP0 and APP1; precision other than 8 refused | `testImageDictionaryComesFromFrameHeader`, `testGreyJPEGIsDeviceGray`, `testFrameHeaderRefusesPrecisionOtherThanEight` |
| `storesRGB` outcomes | RGB component ids, Adobe transform 0, transform 1, fill bytes before a marker | `testRGBComponentIDsAreRefused`, `testRGBStoredJPEGIsRefused`, `testYCbCrAdobeJPEGIsAccepted`, `testFillByteDoesNotHideRGBAPP14` |
| Metadata scrub integration | Exif and XMP stripped, ICC profile not copied, embedded bytes are the scrubbed JPEG | `testInputMetadataIsStripped`, `testICCProfileIsNotCopiedIntoThePDF`, `testEmbeddedImageIsTheScrubbedJPEG` |
| Writer structure | Header, object counts, media box table, xref offsets, byte-identical fixture, determinism, forbidden names absent | `testOnlyAllowedObjects`, `testPageSizeTable`, `testXrefOffsetsPointAtObjects`, `testTwoPageFixtureIsByteIdentical`, `testDeterministic`, `testForbiddenNamesAbsent` |
| Round trip | PDFKit reads two pages with no text and no annotations; ink and luma | `testPDFKitRoundTrip` |
| `FlatPDFCheck.check` pass path | Writer output, checked-in fixture, size table including 3 and 14,400, incremental update, `%%EOF` with CRLF or no newline | `testWriterOutputPasses`, `testCheckedInFixturePasses`, `testPageSizeTablePasses`, `testFileWithoutXrefOrTrailerIsIncomplete`, `testIncompleteFileIsCaught` |
| `check` not-PDF guard | Empty data, plain text, a JPEG | `testNotPDF` |
| Forbidden names | Every list member, `#xx` escapes, whole-name matching, names inside strings and comments, names inside unfiltered streams, hex strings decoded, outline action names, `/ID`, `/Encrypt` | `testEveryForbiddenNameIsCaught`, `testHexEscapedNamesAreDecoded`, `testBrokenHexEscapeIsCaught`, `testNamesAreMatchedWhole`, `testForbiddenNameInsideAStringOrCommentIsStillCaught`, `testForbiddenNameInAnUnfilteredStreamIsCaught`, `testHexStringsAreNameScanned`, `testOutlineActionIsCaught`, `testEncryptIsForbidden` |
| Types and subtypes | ObjStm, disallowed type, escaped type, disallowed subtype, indirect type, nested type not counted | `testObjectStreamIsRefused`, `testTypeOutsideTheWritersListIsCaught`, `testSubtypeOtherThanImageIsCaught`, `testIndirectTypeIsCaught`, `testNestedTypeDoesNotCountAsThePage` |
| Streams | Image body skipped, bad image data, non-JPEG body scanned, second stream, missing, indirect, doubled and wrong lengths, truncated file, filter chain, FFilter, second dictionary, nested image dictionary | `testNameBytesInsideImageDataAreSkipped`, `testImageBodyMustBeAJPEGWithNoMetadata`, `testImageBodyThatIsNotAJPEGIsScanned`, `testSecondStreamInOneObjectIsCaught`, `testOversizedLengthIsCaught`, `testMissingOrIndirectLengthIsCaught`, `testTruncatedFileIsCaught`, `testFilterOtherThanDCTOnImageIsCaught`, `testStreamWithASecondDictionaryIsFiltered`, `testNestedDictionaryCannotPoseAsTheImage` |
| Media boxes | Outside range, missing, nested, no endobj | `testMediaBoxOutsideRangeIsCaught`, `testPageWithoutMediaBoxIsCaught`, `testNestedDictionaryCannotPoseAsTheImage`, `testPageWithoutEndobjIsStillChecked` |
| Strings and inline images | Literal string, broken hex string, spanning literal, inline BI/ID/EI, literal holding `%` | `testStringsThatCouldHideObjectsAreCaught`, `testInlineImageInContentStreamIsCaught` |
| Incompleteness | Header alone, cut file, no catalog or page, trailer `/Type`, array or non-dictionary objects, tail state machine | `testFileWithoutXrefOrTrailerIsIncomplete`, `testIncompleteFileIsCaught` |
| Violation text | Three descriptions and the printable cut | `testViolationTextNamesNoContent` |

## Gaps

One row per untested branch or error path. "Reachability" says whether a test can reach it with
today's fixtures or whether it is defensive. The nearest existing test file is the one that
covers the surrounding behaviour. Line numbers are against origin/main 035289cd.

| ID | Source | Untested branch or path | Reachability | Nearest existing test file |
|---|---|---|---|---|
| W1 | `Sources/CheapshotPortable/PDF/FlatPDFWriter.swift:134` | `frameHeader` returns nil on a scan (`FF DA`) or end (`FF D9`) marker reached before a frame | Testable: call `frameHeader` directly on crafted bytes (an existing test already calls it directly) | `Tests/CheapshotPortableTests/FlatPDFWriterTests.swift` |
| W2 | `Sources/CheapshotPortable/PDF/FlatPDFWriter.swift:136` | `frameHeader` refuses a segment whose length is below 2 or runs past the data | Testable directly: `FF D8 FF E0 00 01` (length 1) and a length that runs past the buffer | `Tests/CheapshotPortableTests/FlatPDFWriterTests.swift` |
| W3 | `Sources/CheapshotPortable/PDF/FlatPDFWriter.swift:140` | `length >= 8` half of the frame guard (only the precision half is tested) | Testable directly: a SOF with length 4 | `Tests/CheapshotPortableTests/FlatPDFWriterTests.swift` |
| W4 | `Sources/CheapshotPortable/PDF/FlatPDFWriter.swift:144` | Frame guard refuses a zero width, a zero height, or a payload shorter than `8 + 3 * n` | Testable directly: a SOF0 with height 0, then one with width 0, then one declaring 2 components in an 11-byte payload | `Tests/CheapshotPortableTests/FlatPDFWriterTests.swift` |
| W5 | `Sources/CheapshotPortable/PDF/FlatPDFWriter.swift:132` | `frameHeader` returns nil when the marker walk stops on a byte that is not `FF` | Testable directly: `FF D8 FF E0 00 04 00 00 41 41 41 41` | `Tests/CheapshotPortableTests/FlatPDFWriterTests.swift` |
| W6 | `Sources/CheapshotPortable/PDF/FlatPDFWriter.swift:167` | `storesRGB` returns true (refuse) when a segment header runs past the data | Testable directly: `FF D8 FF` | `Tests/CheapshotPortableTests/FlatPDFWriterTests.swift` |
| W7 | `Sources/CheapshotPortable/PDF/FlatPDFWriter.swift:172` | `storesRGB` returns true when a segment length is below 2 or its end passes the data | Testable directly: `FF D8 FF E1 00 01 41` and a length that overruns | `Tests/CheapshotPortableTests/FlatPDFWriterTests.swift` |
| W8 | `Sources/CheapshotPortable/PDF/FlatPDFWriter.swift:174` | APP14 shorter than 12 payload bytes, or with a magic other than `Adobe`, is not treated as an RGB declaration | Testable directly: an APP14 with a 3-byte payload followed by SOS (`FF D8 FF EE 00 05 41 64 6F FF DA 00 08`; the SOS needs two bytes after `FF DA`, since the guard at `:167` is `m + 2 < b.count`, or `storesRGB` returns true), and one with a 12-byte non-Adobe payload whose transform byte is 0 (`Adobf`, then version, flags and transform `00`) | `Tests/CheapshotPortableTests/FlatPDFWriterTests.swift` |
| W9 | `Sources/CheapshotPortable/PDF/FlatPDFWriter.swift:179` | `storesRGB` returns true when the walk stops before the scan (not a marker byte) | Testable directly: `FF D8 41 41 41 41` | `Tests/CheapshotPortableTests/FlatPDFWriterTests.swift` |
| W10 | `Sources/CheapshotPortable/PDF/FlatPDFWriter.swift:198` | `pad10`'s `max(0, 10 - s.count)` zero (clamped) branch, for an offset with more than 10 digits | Defensive: needs a PDF over 10 GB, so no unit test can reach it; `pad10` is private | `Tests/CheapshotPortableTests/FlatPDFWriterTests.swift` |
| W11 | `Sources/CheapshotPortable/PDF/FlatPDFWriter.swift:33`, `:36`, `:37` | `WriteError.description` for `emptyDocument`, `unsupportedComponents` and `unsupportedColourTransform` (only `invalidPageSize` and `badJPEG` are pinned) | Testable directly | `Tests/CheapshotPortableTests/FlatPDFWriterTests.swift` |
| C1 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:178` | The startxref number's where-guard fails for a non-numeric word or one over 20 characters, so the tail resets and the file is incomplete. The `!w.isEmpty` half is defensive: `nextToken` never makes an empty word | Testable: edit `startxref\n<number>\n` to `startxref\nx<number>\n` and to a 23-digit number | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C2 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:195` | A `/Type` or `/Subtype` value with a broken `#xx` escape is left to the name scan and adds no `disallowedType("?")` | Testable: edit `/Type /Catalog` to `/Type /Inf#zz` | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C3 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:257` | `ownType` returns nil when an object holds two `/Type` entries, so the object is not counted as a page or catalog | Testable: edit the page object's `/Type /Page` to `/Type /Page /Type /Page` | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C4 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:257` | `ownType` returns nil when the `/Type` value is not one direct name (for example an array) | Testable: edit the page object's `/Type /Page` to `/Type [ /Page ]` | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C5 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:354` | `entries` returns nil on a non-name key or a broken key escape, so the stream has no readable length | Testable: insert `6 0 obj\n<< /Length 4 1 >>\nstream\nxyzw\nendstream\nendobj\n`, and the same with `/Len#zz 4 /Length 4` | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C6 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:358` | `entries` returns nil for a dictionary that is never closed | Testable: insert `6 0 obj\n<< /Length 4\nstream\nxyzw\nendstream\nendobj\n` | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C7 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:364` | `valueEnd` returns nil when a key has no value at all | Testable: insert `6 0 obj\n<< /K\nstream\nxyzw\nendstream\nendobj\n` | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C8 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:374` | `valueEnd` returns nil on mismatched brackets | Testable: insert `6 0 obj\n<< /Length [4 5 >>\nstream\nxyzw\nendstream\nendobj\n` | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C9 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:380` | `valueEnd` returns nil on an unclosed bracket | Testable: insert `6 0 obj\n<< /Length [4\nstream\nxyzw\nendstream\nendobj\n` | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C10 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:381` | `valueEnd` returns nil when a value starts with `]` or `>>` | Testable: insert `6 0 obj\n<< /Length >>\nstream\nxyzw\nendstream\nendobj\n` | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C11 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:307` | `streamBody` refuses a length word that holds a non-digit (the digit-only, length and digit-count halves are tested). The `!text.isEmpty` half is defensive: `nextToken` never makes an empty word, and `/Length  >>` stops at `valueEnd` first, as C10 covers | Testable: insert `6 0 obj\n<< /Length +4 >>\nstream\nxyzw\nendstream\nendobj\n`. The input must be one `Int` accepts: `Int("+4")` is 4, so only the digit-only clause refuses it, while `12a` is also refused by `Int(text)` at `:308` and would pass with the clause deleted | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C12 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:311` | `streamBody` accepts CRLF after the `stream` keyword (the writer emits LF, which is tested) | Testable: edit `>>\nstream\n` to `>>\nstream\r\n` | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C13 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:313` | `streamBody` refuses a keyword followed by neither CRLF nor LF (for example a bare CR) | Testable: insert `6 0 obj\n<< /Length 4 >>\nstream\rxyzw\nendstream\nendobj\n` (an edit of the first `>>\nstream\n` would hit the content stream, and the early return would leave the image bytes to the name scan) | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C14 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:317` | `streamBody` accepts CRLF between the data and `endstream` (the writer emits no end-of-line before the content stream's `endstream` and an LF before every image's `endstream`; both are tested, and the LF path also through inserted objects) | Testable: insert `6 0 obj\n<< /Length 4 >>\nstream\nxyzw\r\nendstream\nendobj\n` | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C15 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:320` | Not a gap: `testOversizedLengthIsCaught` already reaches this refusal with `jpegLength - 1` and `jpegLength + 2`, which pass the `:314` guard and fail the `endstream` compare | Covered | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C16 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:333` | `streamKind` returns `.filtered` when `entries` is nil | Defensive through `walk`: `streamBody` parses the same tokens first, so this branch cannot run there. Testable only by calling `streamKind` directly with `[.dictOpen, .word("1"), .dictClose]` | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C17 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:336` | `only` returns nil when `Filter` or `Type` appears twice, so the stream is filtered | Testable: edit the image dictionary's `/Filter /DCTDecode` to `/Filter /DCTDecode /Filter /DCTDecode`, and `/Type /XObject` to `/Type /XObject /Type /XObject` | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C18 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:400` | `pageLacksGoodMediaBox` falls back to `adjacent` when the object's dictionary does not parse, and flags a page with no media box | Testable: insert `6 0 obj\n/Type /Page\nendobj\n` | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C19 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:403` | A page with two `/MediaBox` entries is refused | Testable: edit `/MediaBox [0 0 612 792] ` to hold it twice | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C20 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:413-414` | `pdfNumber` refuses `.`, a string over 16 characters, and a string with two points | Testable: media boxes `[0 0 . 792]`, `[0 0 1.2.3 792]`, `[0 0 00000000000000612 792]` (17 characters whose value, 612, is in range, so only the length guard refuses it) | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C21 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:444` | `scanNames` pads an odd nibble count with a trailing 0 before decoding | Testable: edit `/Type /Catalog` to `/Type /Catalog /X <2F496E666F0>` (11 nibbles, decodes to `/Info` plus a NUL), and `/X <2F5823353>` (9 nibbles, decodes to `/X#50`, the name `XP`, only when the last nibble is padded with a trailing 0; dropping it or padding with a leading 0 leaves a broken escape) | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C22 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:288` | A lone `>` is tokenized as a word, not a dictionary close | Testable: edit `/Type /Catalog` to `/Type /Catalog /X >` and assert the file still passes | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C23 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:291` | `)`, `{` and `}` outside a string are tokenized as words | Testable: insert each as a value before `/Length` in a stream object, `6 0 obj\n<< /A ) /Length 4 >>\nstream\nxyzw\nendstream\nendobj\n` and the same with `{` and `}`, and assert the file still passes (a dropped token would shift the keys, and `entries` would fail with `.badStreamLength`) | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C24 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:139` | `endsWithEOF` accepts a single CR after `%%EOF` (CRLF and no newline are tested) | Testable: edit `%%EOF\n` to `%%EOF\r` | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C25 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:74` | `Violation.description` for `notPDF`, `malformedName`, `objectStream`, `disallowedSubtype`, `filteredStream`, `badImageData`, `badMediaBox`, `malformedString`, `inlineImage` and `incomplete` (three are pinned) | Testable directly | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C26 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:129` | `contentViolation` passes a well-formed hex string in an unfiltered content stream. Not a separate branch (any token that is neither a word nor a broken string passes, as `/Im1` does in every content stream); it pins a kind of input | Testable: append ` <41>` to the content stream, editing its `/Length` to match | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| W12 | `Sources/CheapshotPortable/PDF/FlatPDFWriter.swift:191` | `number` zero-pads the decimal part to four digits before trimming; no test has a fraction under 1000/10000, so deleting the padding leaves every test green and writes `612.0024` as `612.24` | Testable directly | `Tests/CheapshotPortableTests/FlatPDFWriterTests.swift` |
| W13 | `Sources/CheapshotPortable/PDF/FlatPDFWriter.swift:137` | `frameHeader` accepts a progressive frame (`marker == 0xC2`, SOF2); every fixture is baseline SOF0 | Testable directly: `FF D8 FF C2 00 0B 08 00 08 00 08 01 01 11 00` (SOF2, height 8, width 8, 1 component) | `Tests/CheapshotPortableTests/FlatPDFWriterTests.swift` |
| C27 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:129` | `contentViolation` refuses `ID` and `EI` on their own; both existing inline-image tests put `BI` first, so the walk returns before reaching them | Testable: a content stream holding ` ID ` (no `BI`), `/Length` edited to match | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |
| C28 | `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:208-213` | `xref` or `trailer` closes an object left open (no `endobj`), so the xref and trailer tokens do not pile onto it and its own `/Type` still counts; `testPageWithoutEndobjIsStillChecked` closes its object with the next `obj` instead. A media-box test does not cover this: without the arm, `endObject()` at end of file (`:245`) still reads the first dictionary and reports `.badMediaBox`. What the arm protects is `ownType` (`:253`) | Testable: make the open object the only catalog (edit `/Type /Catalog` to `/Type /Pages`, insert `6 0 obj\n<< /Type /Catalog >>\n` just before `xref`); for `trailer`, the same object just before `trailer`, read through `walk`, since an `obj` after `xref` resets the tail and `check` reports `.incomplete` either way | `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` |

## Suggested tests

One suggested test per gap, with the single assertion that proves it. Test names fit the class
that owns the helpers (`FlatPDFWriterTests` for W rows, `FlatPDFCheckTests` for C rows). For the
defensive rows the assertion pins the reachable side and the comment records why the branch
itself cannot be forced; where an existing test already pins that side, the row names it and no
new test is needed.

| ID | Suggested test | Assertion |
|---|---|---|
| W1 | `FlatPDFWriterTests.testFrameHeaderRefusesAScanOrEndBeforeAFrame` | `XCTAssertNil(FlatPDFWriter.frameHeader(Data([0xFF, 0xD8, 0xFF, 0xDA, 0, 8, 1, 1, 0, 0, 0, 0])))` and the same with `0xD9` |
| W2 | `FlatPDFWriterTests.testFrameHeaderRefusesABadSegmentLength` | `XCTAssertNil(FlatPDFWriter.frameHeader(Data([0xFF, 0xD8, 0xFF, 0xE0, 0, 1])))` and a length that overruns the buffer |
| W3 | `FlatPDFWriterTests.testFrameHeaderRefusesAShortFrameSegment` | `XCTAssertNil(FlatPDFWriter.frameHeader(Data([0xFF, 0xD8, 0xFF, 0xC0, 0, 4, 8, 0])))` |
| W4 | `FlatPDFWriterTests.testFrameHeaderRefusesAZeroSideOrShortPayload` | `XCTAssertNil` for `[FF D8 FF C0 00 0B 08 00 00 00 08 01 01 11 00]` (height 0), the width-0 variant, and a 2-component frame whose length is 11 |
| W5 | `FlatPDFWriterTests.testFrameHeaderRefusesANonMarkerByte` | `XCTAssertNil(FlatPDFWriter.frameHeader(Data([0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 0, 0, 0x41, 0x41, 0x41, 0x41])))` |
| W6 | `FlatPDFWriterTests.testStoresRGBRefusesATruncatedSegmentHeader` | `XCTAssertTrue(FlatPDFWriter.storesRGB(Data([0xFF, 0xD8, 0xFF]), frameIDs: [1, 2, 3]))` |
| W7 | `FlatPDFWriterTests.testStoresRGBRefusesABadSegmentLength` | `XCTAssertTrue(FlatPDFWriter.storesRGB(Data([0xFF, 0xD8, 0xFF, 0xE1, 0, 1, 0x41]), frameIDs: [1, 2, 3]))` and the same with length `0, 0x10` (16 bytes, past the 7-byte buffer) |
| W8 | `FlatPDFWriterTests.testShortOrNonAdobeAPP14IsNotAnRGBDeclaration` | `XCTAssertFalse(FlatPDFWriter.storesRGB(Data([0xFF, 0xD8, 0xFF, 0xEE, 0, 5, 0x41, 0x64, 0x6F, 0xFF, 0xDA, 0, 8]), frameIDs: [1, 2, 3]))`, and `XCTAssertFalse` for a 12-byte `Adobf` payload with transform 0: `Data([0xFF, 0xD8, 0xFF, 0xEE, 0, 0x0E, 0x41, 0x64, 0x6F, 0x62, 0x66, 0, 0x64, 0, 0, 0, 0, 0, 0xFF, 0xDA, 0, 8])` |
| W9 | `FlatPDFWriterTests.testStoresRGBRefusesWhenTheWalkStopsEarly` | `XCTAssertTrue(FlatPDFWriter.storesRGB(Data([0xFF, 0xD8, 0x41, 0x41, 0x41, 0x41]), frameIDs: [1, 2, 3]))` |
| W10 | None new: the branch needs an offset over 10 digits, so only a file over 10 GB reaches it | The reachable side, every offset padded to 10 digits: `XCTAssertNotNil(Self.latin1(try FlatPDFWriter.write(pages: Self.fixedPages)).range(of: #"xref\n0 9\n0000000000 65535 f \n(\d{10} 00000 n \n){8}trailer\n"#, options: .regularExpression))` |
| W11 | `FlatPDFWriterTests.testEveryWriteErrorHasText` | `XCTAssertEqual(FlatPDFWriter.WriteError.emptyDocument.description, "no pages")`, `"page 1: 2 colour components (only 1 or 3)"` for `.unsupportedComponents(page: 0, 2)`, `"page 1: colour stored as RGB, not YCbCr"` for `.unsupportedColourTransform(page: 0)` |
| C1 | `FlatPDFCheckTests.testStartxrefWithoutANumberIsIncomplete` | `XCTAssertEqual(FlatPDFCheck.check(Self.edit(pdf, "startxref\n", "startxref\nx")), [.incomplete])` and the 23-digit variant |
| C2 | `FlatPDFCheckTests.testBrokenEscapeAsATypeValueAddsNoQuestionMark` | `XCTAssertEqual(Set(FlatPDFCheck.check(Self.edit(pdf, "/Type /Catalog", "/Type /Inf#zz"))), [.malformedName, .incomplete])` |
| C3 | `FlatPDFCheckTests.testObjectWithTwoTypeEntriesIsNotAPage` | `XCTAssertEqual(FlatPDFCheck.check(Self.edit(pdf, "/Type /Page /", "/Type /Page /Type /Page /")), [.incomplete])` |
| C4 | `FlatPDFCheckTests.testTypeValueThatIsAnArrayIsNotDirect` | `XCTAssertTrue(FlatPDFCheck.check(Self.edit(pdf, "/Type /Page /", "/Type [ /Page ] /"))` contains both `.disallowedType("?")` and `.incomplete` (no page is counted, which is the `ownType` guard at `:257`; `.disallowedType` alone is already pinned by `testIndirectTypeIsCaught`) |
| C5 | `FlatPDFCheckTests.testDictionaryWithANonNameKeyHasNoLength` | `XCTAssertEqual(FlatPDFCheck.check(Self.inserting("6 0 obj\n<< /Length 4 1 >>\nstream\nxyzw\nendstream\nendobj\n", into: pdf)), [.badStreamLength])`, and `.contains(.badStreamLength)` for `<< /Len#zz 4 /Length 4 >>` (the name scan also adds `.malformedName`) |
| C6 | `FlatPDFCheckTests.testUnclosedDictionaryHasNoLength` | `XCTAssertEqual(FlatPDFCheck.check(Self.inserting("6 0 obj\n<< /Length 4\nstream\nxyzw\nendstream\nendobj\n", into: pdf)), [.badStreamLength])` |
| C7 | `FlatPDFCheckTests.testKeyWithoutAValueHasNoLength` | `XCTAssertEqual(FlatPDFCheck.check(Self.inserting("6 0 obj\n<< /K\nstream\nxyzw\nendstream\nendobj\n", into: pdf)), [.badStreamLength])` |
| C8 | `FlatPDFCheckTests.testMismatchedBracketsInAValueHaveNoLength` | `XCTAssertEqual(FlatPDFCheck.check(Self.inserting("6 0 obj\n<< /Length [4 5 >>\nstream\nxyzw\nendstream\nendobj\n", into: pdf)), [.badStreamLength])` |
| C9 | `FlatPDFCheckTests.testUnclosedBracketInAValueHasNoLength` | `XCTAssertEqual(FlatPDFCheck.check(Self.inserting("6 0 obj\n<< /Length [4\nstream\nxyzw\nendstream\nendobj\n", into: pdf)), [.badStreamLength])` |
| C10 | `FlatPDFCheckTests.testCloseTokenAsAValueHasNoLength` | `XCTAssertEqual(FlatPDFCheck.check(Self.inserting("6 0 obj\n<< /Length >>\nstream\nxyzw\nendstream\nendobj\n", into: pdf)), [.badStreamLength])` |
| C11 | `FlatPDFCheckTests.testLengthThatIsNotANumberIsCaught` | `XCTAssertEqual(FlatPDFCheck.check(Self.inserting("6 0 obj\n<< /Length +4 >>\nstream\nxyzw\nendstream\nendobj\n", into: pdf)), [.badStreamLength])`. Checked by a probe run: it passes on this tree and fails (`[]`) with the digit-only clause at `:307` deleted |
| C12 | `FlatPDFCheckTests.testCRLFAfterStreamKeywordIsAccepted` | `XCTAssertEqual(FlatPDFCheck.check(Self.edit(pdf, ">>\nstream\n", ">>\nstream\r\n")), [])` |
| C13 | `FlatPDFCheckTests.testBareCRAfterStreamKeywordIsCaught` | `XCTAssertEqual(FlatPDFCheck.check(Self.inserting("6 0 obj\n<< /Length 4 >>\nstream\rxyzw\nendstream\nendobj\n", into: pdf)), [.badStreamLength])` |
| C14 | `FlatPDFCheckTests.testCRLFBeforeEndstreamIsAccepted` | `XCTAssertEqual(FlatPDFCheck.check(Self.inserting("6 0 obj\n<< /Length 4 >>\nstream\nxyzw\r\nendstream\nendobj\n", into: pdf)), [])` |
| C15 | None new: already covered | `XCTAssertTrue(FlatPDFCheck.check(bad).contains(.badStreamLength), length)` (the existing `testOversizedLengthIsCaught` assertion) |
| C16 | `FlatPDFCheckTests.testStreamKindWithAnUnreadableDictionaryIsFiltered` | `if case .filtered = FlatPDFCheck.streamKind([.dictOpen, .word("1"), .dictClose]) {} else { XCTFail("expected filtered") }` |
| C17 | `FlatPDFCheckTests.testRepeatedFilterOrTypeIsFiltered` | `XCTAssertTrue(FlatPDFCheck.check(Self.edit(pdf, "/Filter /DCTDecode", "/Filter /DCTDecode /Filter /DCTDecode")).contains(.filteredStream))` and the repeated-`/Type` variant |
| C18 | `FlatPDFCheckTests.testPageObjectWithoutADictionaryIsStillChecked` | `XCTAssertTrue(FlatPDFCheck.check(Self.inserting("6 0 obj\n/Type /Page\nendobj\n", into: pdf)).contains(.badMediaBox))` |
| C19 | `FlatPDFCheckTests.testTwoMediaBoxesAreCaught` | `XCTAssertTrue(FlatPDFCheck.check(Self.edit(pdf, "/MediaBox [0 0 612 792] ", "/MediaBox [0 0 612 792] /MediaBox [0 0 612 792] ")).contains(.badMediaBox))` |
| C20 | `FlatPDFCheckTests.testMalformedMediaBoxNumbersAreCaught` | `XCTAssertTrue(FlatPDFCheck.check(Self.edit(pdf, "/MediaBox [0 0 612 792]", "/MediaBox [0 0 \(w) 792]")).contains(.badMediaBox))` for `w` in `.`, `1.2.3` and `00000000000000612` |
| C21 | `FlatPDFCheckTests.testOddHexNibbleCountIsPadded` | `XCTAssertEqual(FlatPDFCheck.check(Self.edit(pdf, "/Type /Catalog", "/Type /Catalog /X <2F496E666F0>")), [.forbiddenName("Info")])` and `XCTAssertEqual(FlatPDFCheck.check(Self.edit(pdf, "/Type /Catalog", "/Type /Catalog /X <2F5823353>")), [])` |
| C22 | `FlatPDFCheckTests.testLoneGreaterThanIsAWord` | `XCTAssertEqual(FlatPDFCheck.check(Self.edit(pdf, "/Type /Catalog", "/Type /Catalog /X >")), [])` |
| C23 | `FlatPDFCheckTests.testBraceTokensAreWords` | `XCTAssertEqual(FlatPDFCheck.check(Self.inserting("6 0 obj\n<< /A \(c) /Length 4 >>\nstream\nxyzw\nendstream\nendobj\n", into: pdf)), [])` for `c` in `)`, `{` and `}` |
| C24 | `FlatPDFCheckTests.testEndMarkerWithABareCRIsAccepted` | `XCTAssertEqual(FlatPDFCheck.check(Self.edit(pdf, "%%EOF\n", "%%EOF\r")), [])` |
| C25 | `FlatPDFCheckTests.testEveryViolationHasText` | `XCTAssertEqual(V.notPDF.description, "not a PDF")`, and the nine other strings listed above |
| C26 | `FlatPDFCheckTests.testHexStringInContentStreamPasses` | `XCTAssertEqual(FlatPDFCheck.check(<content stream with " <41>" and matching /Length>), [])` |
| W12 | `FlatPDFWriterTests.testPageSideKeepsLeadingZerosInTheFraction` | `XCTAssertEqual(FlatPDFWriter.number(612.0024), "612.0024")` and `XCTAssertEqual(FlatPDFWriter.number(3.05), "3.05")` |
| W13 | `FlatPDFWriterTests.testFrameHeaderReadsAProgressiveFrame` | `XCTAssertNotNil(FlatPDFWriter.frameHeader(Data([0xFF, 0xD8, 0xFF, 0xC2, 0, 0x0B, 8, 0, 8, 0, 8, 1, 1, 0x11, 0])))` |
| C27 | `FlatPDFCheckTests.testInlineImageOperatorsWithoutBIAreCaught` | `XCTAssertTrue(FlatPDFCheck.check(<content stream with " ID " and matching /Length>).contains(.inlineImage))`, and the same for `EI` |
| C28 | `FlatPDFCheckTests.testObjectLeftOpenBeforeXrefKeepsItsType` | `let base = Self.edit(try Self.onePage(), "/Type /Catalog", "/Type /Pages")`; `XCTAssertEqual(FlatPDFCheck.check(Self.inserting("6 0 obj\n<< /Type /Catalog >>\n", into: base)), [])`, and for `trailer`: `XCTAssertTrue(FlatPDFCheck.walk([UInt8](Self.edit(base, "trailer\n", "6 0 obj\n<< /Type /Catalog >>\ntrailer\n")), { _ in }).types.contains("Catalog"))`. Checked by a probe run: both pass on this tree and both fail with the `case "xref", "trailer":` arm deleted, while the earlier media-box version still passed without it |
