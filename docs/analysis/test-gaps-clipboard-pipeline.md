# Test gaps: Clipboard and Pipeline

Advisory, read-only analysis (CHE-586). No production code and no test was changed. The two
sources and every Clipboard and Pipeline test were read in full with the Read tool.

Scope: built as `9931d043` on `6f0ac742`; reviewed on the rebased branch against the current tree
origin/main `e5a2ec19`. `Clipboard.swift` and `Pipeline.swift` did not change between the two, so
every line number below is the same on both.

## Summary

`Sources/CheapshotCore/Clipboard/Clipboard.swift` and `Sources/CheapshotCore/Pipeline/Pipeline.swift`
are both well covered: the clipboard seam, the pasteboard reader, the rules-file loader, the
redaction and per-line/per-page slot filling, the banded text-path guard, the dispatcher, the text
size cap and the UTF-16 decoder all have direct or end-to-end tests. The remaining gaps are narrow:
four in the pasteboard implementation, and nine in Pipeline, mostly fallback branches that only run
on an unusual input (a missing text file, a directory or empty file read, an unclosed bracket, a
zero-area box) or that need a banded image where the guard actually emits main's page.

13 untested branches or error paths were found. None is a known defect: each is a branch whose
behaviour no test pins. The one that matters for redaction is G5 (with G6 behind it): the CHE-133
text path guard's emit-main branch in `readImage` is pinned only at the `bandsShow` unit level, so a
regression in how `readImage` swaps in main's page would not fail any test.

## Covered paths

| File | Path covered | Tests that exercise it |
|---|---|---|
| Clipboard.swift | `ClipboardSource` extension defaults (`fileItemCount`, `holdsFileItems`, `readFileURL`) for zero, one and two URLs, and the one-URL-but-two-items guard | `Tests/CheapshotCoreTests/ClipboardDefaultsTests.swift` (all four tests) |
| Clipboard.swift | Fake clipboard model: text never read, replace leaves one item, unresolvable items hide the icon, file URLs hide the image, two file URLs give no single URL | `Tests/CheapshotCLITests/ClipboardTests.swift` |
| Clipboard.swift | `PasteboardClipboard` reads: PNG, PNG over TIFF, JPEG and HEIC by name, text-only and empty pasteboards, file URL hides the Finder icon, one and two file URLs, Finder reference URL resolution, invalid file-url data, web URL | `Tests/CheapshotCLITests/ClipboardTests.swift` |
| Clipboard.swift | `PasteboardClipboard.replace` success for `.text` and `.png`, old contents cleared, one item written | `Tests/CheapshotCLITests/ClipboardTests.swift` (`testReplaceClearsThenWritesOneItem`) |
| Clipboard.swift | CLI read mode: image, copied image file, copied PDF, file wins over icon, two files, gone file, changed during read, text-only, empty, unreadable bytes, folder, no clipboard, blank small and screenshot-like, usage errors, rules mark, stats/no-ledger | `Tests/CheapshotCLITests/ClipboardModeTests.swift` |
| Clipboard.swift | CLI clipboard-out: masked PNG back, PDF to text, weakened-run mark, changed-during-read, blank, failed write, JSON build failure, mask failures, usage | `Tests/CheapshotCLITests/ClipboardOutTests.swift` |
| Pipeline.swift | `rulesSource` precedence (explicit, `$CHEAPSHOT_RULES`, default next to ledger) and `redactor` strict named file vs lenient default file | `Tests/CheapshotCoreTests/PipelineTests.swift` (`testRulesSourcePrecedence`, `testRedactorFromRules`) |
| Pipeline.swift | `ruleSelection` through the CLI: named-file strict errors, default-file lenient warnings, unknown `--preset`, `--all-rules`, presets and disabled rules | `Tests/CheapshotCLITests/RulesFlagsTests.swift` |
| Pipeline.swift | `redact` and both `redactLines` overloads: `.raw` early return, joined redaction, rule that eats a newline, CR and CRLF, line holding a newline, fence-keyed rules, foreign text | `Tests/CheapshotCoreTests/RedactLinesWithheldTests.swift`, `Tests/CheapshotCoreTests/RedactLinesFromTextTests.swift` |
| Pipeline.swift | `redactPages`: fast path, per-page withhold, page break, empty page, forged marker, marker rule, raw marker lines, CR | `Tests/CheapshotCoreTests/RedactLinesFromTextTests.swift`, `Tests/CheapshotCoreTests/RedactLinesPageMarkerPinTests.swift` |
| Pipeline.swift | `bandsShow` string overload and lines overload, including the spatial checks and `spansShow` | `Tests/CheapshotCoreTests/PipelineBandsGuardTests.swift`, `Tests/CheapshotCoreTests/BandsTextPathTests.swift` |
| Pipeline.swift | `readText` trailing-newline drop, markup decode, and `.raw` verbatim | `Tests/CheapshotCoreTests/PipelineTests.swift`, `Tests/CheapshotCoreTests/MarkupTextLeakTests.swift` |
| Pipeline.swift | `readImage` from path, data and pixels, pixel-size override, unreadable image, confidence floor | `Tests/CheapshotCoreTests/PipelineTests.swift`, `Tests/CheapshotCoreTests/RedactImageTests.swift` |
| Pipeline.swift | `readPDF` text and scan lanes, forceOCR, raw, page OCR status | `Tests/CheapshotCoreTests/PipelineTests.swift`, `Tests/CheapshotCoreTests/RedactLinesWithheldTests.swift` |
| Pipeline.swift | `kind`, `typedName`, `linkChain`, `markupFormat` and the dispatcher for image, PDF, text, unknown names, textFiles off, symlinks and markup chains | `Tests/CheapshotCoreTests/PipelineTests.swift`, `Tests/CheapshotCoreTests/MarkupTextLeakTests.swift` |
| Pipeline.swift | `readTextFile` size cap, FIFO refusal, UTF-16 BOM decoding, `decodeText` errors, endless source | `Tests/CheapshotCoreTests/PipelineTests.swift`, `Tests/CheapshotCLITests/StdinDecodeTests.swift` |
| Pipeline.swift | `Totals`, `ledgerEntries`, `ledgerEntry`, `savings` | `Tests/CheapshotCoreTests/PipelineTests.swift` |

## Gaps

| ID | Source | Untested branch or error path | Nearest existing test file |
|---|---|---|---|
| G1 | `Sources/CheapshotCore/Clipboard/Clipboard.swift:78` | `readImage` never reaches the `.tiff` entry when TIFF is the only image type on the pasteboard. Existing tests use PNG, JPEG and HEIC alone, and TIFF only beside PNG or a file URL. | `Tests/CheapshotCLITests/ClipboardTests.swift` |
| G2 | `Sources/CheapshotCore/Clipboard/Clipboard.swift:79` | The `!data.isEmpty` false branch is never taken: no test puts an empty image payload on a pasteboard to prove it is skipped in favour of the next type. | `Tests/CheapshotCLITests/ClipboardTests.swift` |
| G3 | `Sources/CheapshotCore/Clipboard/Clipboard.swift:96` | `(raw as NSURL).filePathURL` returning nil is never exercised. The "unresolvable" tests fail earlier, at `URL(dataRepresentation:)` or `raw.isFileURL`; a file reference URL whose file was deleted is not tested. | `Tests/CheapshotCLITests/ClipboardTests.swift` |
| G4 | `Sources/CheapshotCore/Clipboard/Clipboard.swift:105` | `PasteboardClipboard.replace` never returns false in a test. The fake clipboard's `failWrites` covers `FakeClipboard`, not the real pasteboard's `setString`/`setData` failure (lines 105 and 106). A real `NSPasteboard` offers no way to make a write fail, so this may stay untestable without a seam. | `Tests/CheapshotCLITests/ClipboardTests.swift` |
| G5 | `Sources/CheapshotCore/Pipeline/Pipeline.swift:381` | The banded text-path guard's true branch (`bandsShow` true: emit main's page, set `mainEmitted`, swap `text` and `report`) is not exercised. No test was found that drives `readImage` on a banded image where `bandsShow` returns true; `PipelineBandsGuardTests` and `BandsTextPathTests` call `bandsShow` directly and never `readImage`. | `Tests/CheapshotCoreTests/PipelineTests.swift` |
| G6 | `Sources/CheapshotCore/Pipeline/Pipeline.swift:399` | `thin: checked.thin(emitting: mainEmitted)` with a non-nil `mainEmitted` is never exercised, because it is only set on the G5 branch. | `Tests/CheapshotCoreTests/PipelineTests.swift` |
| G7 | `Sources/CheapshotCore/Pipeline/Pipeline.swift:435` | `placeholderNames(.raw)` returning the empty set is untested; every caller passes `.redact`. | `Tests/CheapshotCoreTests/PipelineBandsGuardTests.swift` |
| G8 | `Sources/CheapshotCore/Pipeline/Pipeline.swift:447` | `pieces` with an unclosed `[` (no `]` found) keeps the bracket and the rest as literal text; no test has such a line. | `Tests/CheapshotCoreTests/PipelineBandsGuardTests.swift` |
| G9 | `Sources/CheapshotCore/Pipeline/Pipeline.swift:492` | `hiddenSpans` dropping an empty span (`spans.filter { !$0.isEmpty }`) is not exercised; no fixture has a token immediately followed by a literal that matches at the same cursor. | `Tests/CheapshotCoreTests/PipelineBandsGuardTests.swift` |
| G10 | `Sources/CheapshotCore/Pipeline/Pipeline.swift:552` | `overlapsHalf` refusing a zero-area intersection (`i.width > 0, i.height > 0` false) is untested; existing boxes either overlap with area or do not intersect at all. The guard only changes the answer when one box has zero area (the area test below it would pass `0 >= 0`), so only such a box pins it. | `Tests/CheapshotCoreTests/PipelineBandsGuardTests.swift` |
| G11 | `Sources/CheapshotCore/Pipeline/Pipeline.swift:794` | `readTextFile` on a missing or unopenable path (attributes nil, `stat` fails, `FileHandle` nil) throwing `unreadableText` is not tested directly; every existing case uses a file that exists. | `Tests/CheapshotCoreTests/PipelineTests.swift` |
| G12 | `Sources/CheapshotCore/Pipeline/Pipeline.swift:796` | The bounded read throwing is untested. `try?` covers the whole `read(upToCount:) ?? Data()` expression, so a throw makes the guard fail and `readTextFile` throws `unreadableText`; `read(path:)` then tries the image decoder (line 752) and rethrows `unreadableText`. A directory under a text name is expected to reach this (the open succeeds, the read fails). | `Tests/CheapshotCoreTests/PipelineTests.swift` |
| G13 | `Sources/CheapshotCore/Pipeline/Pipeline.swift:796` | The `?? Data()` arm (the read returning nil at end of file, an empty file) is untested: no test reads a zero-byte text file, which should come back as empty text. | `Tests/CheapshotCoreTests/PipelineTests.swift` |

## Suggested tests

| Gap | Test name | One assertion |
|---|---|---|
| G1 | `testReadsTIFFWhenItIsTheOnlyImage` | `XCTAssertEqual(PasteboardClipboard(pb).readImage(), tiff)` after setting only `.tiff` data. |
| G2 | `testEmptyImageDataIsSkipped` | `XCTAssertEqual(clip.readImage(), tiff)` when `.png` holds empty data and `.tiff` holds bytes. |
| G3 | `testUnresolvableFileReferenceURLIsDropped` | `XCTAssertEqual(clip.readFileURLs(), [])` after writing a file, keeping its reference URL on the pasteboard, and deleting the file. |
| G4 | `testReplaceReturnsFalseWhenThePasteboardRefusesTheWrite` | `XCTAssertFalse(clip.replace(with: .text("x")))` on a pasteboard that refuses the write. |
| G5 | `testReadImageEmitsMainPageWhenBandsShow` | `XCTAssertFalse(r.text.contains(token))` on a tall fixture where the banded page alone leaves a cross-line token in clear. |
| G6 | `testReadImageMeasuresThinAgainstTheEmittedMainPage` | `XCTAssertFalse(r.thin)` on a fixture where main's page reads in full but the banded page is thin. |
| G7 | `testPlaceholderNamesIsEmptyForRaw` | `XCTAssertEqual(Pipeline.placeholderNames(.raw), [])`. |
| G8 | `testPiecesKeepsAnUnclosedBracketLiteral` | With `let p = Pipeline.pieces("a [bc", names: ["R"])`, assert `p.count == 1`, `p[0].literal == "a [bc"` and `p[0].token == nil` (the tuple array is not `Equatable`, and a `.first?.token` check alone would also pass on an empty result; one piece is what `Pipeline.swift:457` appends). |
| G9 | `testHiddenSpansDropsAnEmptySpan` | `XCTAssertEqual(Pipeline.hiddenSpans(raw: "x", redacted: "[R]x", names: ["R"]), [])`. |
| G10 | `testOverlapsHalfRefusesAZeroAreaIntersection` | `XCTAssertFalse(Pipeline.overlapsHalf(CGRect(x: 0, y: 0, width: 0, height: 10), CGRect(x: 0, y: 0, width: 10, height: 10)))` (a zero-width box inside another; touching boxes would pass without the guard too). |
| G11 | `testMissingTextFileThrowsUnreadableText` | `XCTAssertEqual(error as? Pipeline.ReadError, .unreadableText)` for a path that does not exist. |
| G12 | `testDirectoryUnderATextNameIsUnreadableText` | `XCTAssertEqual(error as? Pipeline.ReadError, .unreadableText)` for `Pipeline.read` on a directory named `notes.txt`. |
| G13 | `testEmptyTextFileReadsAsEmptyText` | `XCTAssertEqual(try Pipeline.readTextFile(path: empty.path, redaction: .raw).text, "")` for a zero-byte `empty.txt`. |
