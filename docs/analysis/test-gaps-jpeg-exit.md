# Test gaps: JPEG exit and scan verifier

Read-only analysis of the sources. No source file was changed; the tests that close the gaps are new files (listed under "Closed by").
Scope: `Sources/CheapshotCore/Redact/JPEGExit.swift` (164 lines) and `Sources/CheapshotPortable/Redact/JPEGScanVerifier.swift` (471 lines), matched against `Tests/CheapshotCoreTests/JPEGExitTests.swift` and `Tests/CheapshotPortableTests/JPEGScanVerifierTests.swift`. `MetadataScrubJPEG.swift` was read for the order of checks only; its own branches are in [test-gaps-metadata-scrub.md](test-gaps-metadata-scrub.md).
Tree: main 53c6b83. Every source line number below is at that commit.

## Summary

`JPEGExit.sealed` is the last gate every JPEG that `redact` writes passes through: it approves the canvas, strips the candidate, walks its scan with `JPEGScanVerifier`, re-encodes the canvas and refuses any byte that differs. The existing tests cover every refusal kind the exit can return with ordinary input, and the verifier's suite covers most refusal kinds with hand-built files. The gaps were byte-level paths in the verifier that only a crafted file reaches (a code cut by a marker, a restart slot holding another marker, a segment after the scan, a run past coefficient 63, a byte-aligned file with a missing marker) and a few canvas checks in the exit (the 65535 frame limit, a decode array, the order of the checks).

Counts from the line-by-line pass:

| Area | Branches reviewed | With a test | Without a test | Of those, defensive |
|---|---|---|---|---|
| `JPEGScanVerifier.swift` | 61 | 39 | 22 | 8 |
| `JPEGExit.swift` | 30 | 14 | 16 | 10 |

Of the 38 gap rows, 18 are defensive: guards that the scrubber's check, the canvas check or Core Graphics itself make unreachable today. The other 20 (16 never executed, 4 executed but not pinned) are closed by two new test files:

- `Tests/CheapshotPortableTests/JPEGScanVerifierGapTests.swift`: 11 tests, Foundation only, so they run on Windows CI too (floor file `scripts/test-floors/redact-portable/JPEGScanVerifierGapTests`).
- `Tests/CheapshotCoreTests/JPEGExitGapTests.swift`: 6 tests, macOS (Core Graphics and ImageIO).

No finding: every new test passed on main as written. No branch lets an extra byte through.

## Covered

Every row was exercised by the named test at main 53c6b83. Line numbers in the Test column are the test functions.

| Source | Branch | Test |
|---|---|---|
| JPEGScanVerifier.swift:129-130 | a file the scrubber's check flags is `notClean` | JPEGScanVerifierTests.swift:343 |
| JPEGScanVerifier.swift:133 | a clean file goes to the walk | JPEGScanVerifierTests.swift:118 |
| JPEGScanVerifier.swift:156-159 | APP0 must be the exact JFIF payload, else `jfif` | JPEGScanVerifierTests.swift:308, :541 |
| JPEGScanVerifier.swift:161 | APP2 (ICC) is `icc` | JPEGScanVerifierTests.swift:318, JPEGExitTests.swift:158 |
| JPEGScanVerifier.swift:162-164 | DQT recorded by id | JPEGScanVerifierTests.swift:118 |
| JPEGScanVerifier.swift:165-171 | DHT, one or more tables per segment | JPEGScanVerifierTests.swift:118, :464 |
| JPEGScanVerifier.swift:172-173 | DRI read | JPEGScanVerifierTests.swift:118, :208 |
| JPEGScanVerifier.swift:177-181 | SOF0 components read | JPEGScanVerifierTests.swift:118, :141 |
| JPEGScanVerifier.swift:183 | SOF2 is `progressive` | JPEGScanVerifierTests.swift:301, :533 |
| JPEGScanVerifier.swift:226-227 | symbol out of range is `badSymbol` | JPEGScanVerifierTests.swift:255 |
| JPEGScanVerifier.swift:238 | over-subscribed or all-ones table is `badTable` | JPEGScanVerifierTests.swift:269 |
| JPEGScanVerifier.swift:276 | a marker stops the bit reader | JPEGScanVerifierTests.swift:185 |
| JPEGScanVerifier.swift:306 | restart marker inside an MCU is `restartMisplaced` | JPEGScanVerifierTests.swift:208 |
| JPEGScanVerifier.swift:307 | other marker inside the scan is `truncatedScan` | JPEGScanVerifierTests.swift:185 |
| JPEGScanVerifier.swift:316-322 | fast-table decode | JPEGScanVerifierTests.swift:118 |
| JPEGScanVerifier.swift:333 | bits that start no code are `badCode` | JPEGScanVerifierTests.swift:174, :495 |
| JPEGScanVerifier.swift:340 | value bits cut by a marker | JPEGScanVerifierTests.swift:208 (mid-MCU) |
| JPEGScanVerifier.swift:349 | a 0 bit in the padding is `padding` | JPEGScanVerifierTests.swift:180 |
| JPEGScanVerifier.swift:350 | a whole buffered byte left over | JPEGScanVerifierTests.swift:167, :208 |
| JPEGScanVerifier.swift:363 | Td or Ta above 1 is `notBaseline` | JPEGScanVerifierTests.swift:329 |
| JPEGScanVerifier.swift:367 | scan that leaves a component out is `scanSet` | JPEGScanVerifierTests.swift:337 |
| JPEGScanVerifier.swift:368-369 | more than 10 blocks per MCU is `tooManyBlocks` | JPEGScanVerifierTests.swift:141 |
| JPEGScanVerifier.swift:373 | missing DQT is `missingTable` | JPEGScanVerifierTests.swift:246 |
| JPEGScanVerifier.swift:374 | missing AC table is `missingTable` | JPEGScanVerifierTests.swift:246 |
| JPEGScanVerifier.swift:379 | defined but unused table is `unusedTable` | JPEGScanVerifierTests.swift:237 |
| JPEGScanVerifier.swift:389-392 | one-component scan, one block per MCU | JPEGScanVerifierTests.swift:157 |
| JPEGScanVerifier.swift:393-398 | interleaved scan, H x V blocks per component | JPEGScanVerifierTests.swift:141 |
| JPEGScanVerifier.swift:405-406 | restart due: whole byte left is `restartMissing` | JPEGScanVerifierTests.swift:208 |
| JPEGScanVerifier.swift:410 | fill byte where a restart is due is `fillByte` | JPEGScanVerifierTests.swift:196 |
| JPEGScanVerifier.swift:412 | wrong restart index is `restartIndex` | JPEGScanVerifierTests.swift:208, :507 |
| JPEGScanVerifier.swift:422 | scan ends before the last MCU | JPEGScanVerifierTests.swift:185 |
| JPEGScanVerifier.swift:429 | whole byte after the last MCU is `extraData` | JPEGScanVerifierTests.swift:167, :486, JPEGExitTests.swift:213 |
| JPEGScanVerifier.swift:433 | EOI accepted | JPEGScanVerifierTests.swift:118, :464 |
| JPEGScanVerifier.swift:434 | fill byte before EOI is `fillByte` | JPEGScanVerifierTests.swift:196, :523 |
| JPEGScanVerifier.swift:435 | restart after the last MCU is `restartAfterLast` | JPEGScanVerifierTests.swift:208 |
| JPEGScanVerifier.swift:436 | second SOS is `secondScan` | JPEGScanVerifierTests.swift:191, :523 |
| JPEGScanVerifier.swift:455 | EOB ends the block | JPEGScanVerifierTests.swift:118 |
| JPEGScanVerifier.swift:456 | ZRL past coefficient 63 is `runPastBlock` | JPEGScanVerifierTests.swift:280 |
| JPEGScanVerifier.swift:469 | ZRL with no coefficient after it is `zrlBeforeEnd` | JPEGScanVerifierTests.swift:280 |
| JPEGExit.swift:51 | canvas not 8-bit sRGB is `jpeg:canvas` | JPEGExitTests.swift:318 |
| JPEGExit.swift:52 | colour above alpha is `jpeg:premultiplied` | JPEGExitTests.swift:438 |
| JPEGExit.swift:53 | quality outside 0.5...1.0 or not finite is `jpeg:quality` | JPEGExitTests.swift:597 |
| JPEGExit.swift:56 | empty or truncated candidate is `jpeg:unparsable` | JPEGExitTests.swift:586 |
| JPEGExit.swift:58-59 | scan walk refusal is `jpeg:scan:<kind>` | JPEGExitTests.swift:158, :213, :223, :247 |
| JPEGExit.swift:64 | stripped candidate differs from the reference is `jpeg:rebuild` | JPEGExitTests.swift:266, :285, :297 |
| JPEGExit.swift:65 | honest candidate returns the reference | JPEGExitTests.swift:134, :183 |
| JPEGExit.swift:87-88 | layout, depth and bits per pixel | JPEGExitTests.swift:318, :183 |
| JPEGExit.swift:90-91 | RGB model with the sRGB name | JPEGExitTests.swift:318, :505 |
| JPEGExit.swift:118-119 | premultipliedLast and premultipliedFirst | JPEGExitTests.swift:438, :549 |
| JPEGExit.swift:126-127 | default, big and little byte orders | JPEGExitTests.swift:438 |
| JPEGExit.swift:132-133 | provider bytes cover the rows | JPEGExitTests.swift:549 |
| JPEGExit.swift:143 | any colour byte above alpha | JPEGExitTests.swift:438 |
| JPEGExit.swift:153-162 | ImageIO encode succeeds | JPEGExitTests.swift:103 |

## Gaps

One row per branch with no test at main 53c6b83, ranked by what a crafted candidate can reach. "Nearest test" is the closest existing test, which may not assert this branch. "Kind" marks `assert` (the branch runs in a test but nothing pins it), `defensive` (unreachable or near-unreachable today), or `none` (never executed). "Closed by" names the new test, or "kept" for a defensive guard left as is.

| # | Source | Branch | Nearest test | Kind | Test idea | Closed by |
|---|---|---|---|---|---|---|
| 1 | JPEGScanVerifier.swift:408 | restart due on a byte edge with data, not FF Dn, next: `restartMissing` there | JPEGScanVerifierTests.swift:208 | none | Two 64-bit MCUs, DRI 1, no marker between | JPEGScanVerifierGapTests.swift:169 |
| 2 | JPEGScanVerifier.swift:431 | last MCU ends on a byte edge and a data byte follows: `extraData` there | JPEGScanVerifierTests.swift:167 | none | One 64-bit MCU, then one byte | JPEGScanVerifierGapTests.swift:169 |
| 3 | JPEGScanVerifier.swift:437 | a segment (DQT, DHT, DRI) after the scan is `notEOI` | JPEGScanVerifierTests.swift:191 | none | Each segment where EOI is due, check passes, walk refuses | JPEGScanVerifierGapTests.swift:269 |
| 4 | JPEGScanVerifier.swift:462 | an AC run past coefficient 63 is `runPastBlock` | JPEGExitTests.swift:247 | assert | That test asserts the kind on an ASCII scan; which of :456 or :462 fires is not pinned. Hand-built run past 63, offset counted back across a stuffed FF 00 | JPEGScanVerifierGapTests.swift:223 |
| 5 | JPEGScanVerifier.swift:305 | fill byte before the last MCU is `fillByte` | JPEGScanVerifierTests.swift:196 | none | FF FF inside a four-MCU scan | JPEGScanVerifierGapTests.swift:213 |
| 6 | JPEGScanVerifier.swift:413 | another marker where a restart is due is `truncatedScan` | JPEGScanVerifierTests.swift:208 | none | EOI and DQT in the restart slot | JPEGScanVerifierGapTests.swift:255 |
| 7 | JPEGScanVerifier.swift:412 | restart index wraps from D7 to D0 | JPEGScanVerifierTests.swift:208 | none | Ten MCUs, DRI 1, D0..D7 D0 accepted, D1 ninth refused | JPEGScanVerifierGapTests.swift:240 |
| 8 | JPEGScanVerifier.swift:320 | fast-table code cut short by a marker | JPEGScanVerifierTests.swift:185 | none | Three MCUs, scan holds eight bits | JPEGScanVerifierGapTests.swift:194 |
| 9 | JPEGScanVerifier.swift:326 | long code cut short by a marker | JPEGScanVerifierTests.swift:185 | none | 10-bit EOB code, scan holds eight bits | JPEGScanVerifierGapTests.swift:194 |
| 10 | JPEGScanVerifier.swift:328-331 | long code (above 9 bits) decodes on the slow path | JPEGScanVerifierTests.swift:464 | assert | Real ImageIO tables have codes up to 16 bits, so the macOS corpus test likely runs it; no Foundation test does. Hand-built 8-bit and 16-bit AC codes | JPEGScanVerifierGapTests.swift:169 |
| 11 | JPEGScanVerifier.swift:396 | interleaved scan picks each component's own tables (Td, Ta 1) across several MCUs | JPEGScanVerifierTests.swift:141 | none | 24x24 4:2:0 frame, chroma on table 1, four MCUs of six blocks; short and long scans refused | JPEGScanVerifierGapTests.swift:142 |
| 12 | JPEGScanVerifier.swift:374 | missing DC table is `missingTable` | JPEGScanVerifierTests.swift:246 | none | Scan names DC 1, only DC 0 defined | JPEGScanVerifierGapTests.swift:129 |
| 13 | JPEGScanVerifier.swift:176 | frame width or height 0 is `badFrame` | JPEGScanVerifierTests.swift:301 | none | SOF0 with X 0, then Y 0 | JPEGScanVerifierGapTests.swift:112 |
| 14 | JPEGScanVerifier.swift:220 | Huffman table with no codes is `badTable` | JPEGScanVerifierTests.swift:269 | none | DHT with all 16 counts 0 | JPEGScanVerifierGapTests.swift:121 |
| 15 | JPEGExit.swift:51-56 | the order of the checks: canvas, then premultiplied, then quality, then parse | JPEGExitTests.swift:318 | assert | Each check is tested alone. Inputs that fail several checks at once name the first | JPEGExitGapTests.swift:45 |
| 16 | JPEGExit.swift:89 | a side above 65535 (the SOF0 limit) is `jpeg:canvas` | JPEGExitTests.swift:318 | none | 65535x1 seals; 65536x1 and 1x65536 refused | JPEGExitGapTests.swift:69 |
| 17 | JPEGExit.swift:130 | a premultiplied canvas with a decode array is `jpeg:premultiplied` | JPEGExitTests.swift:438 | none | Inverted decode refused; identity decode is dropped by Core Graphics and passes (the test skips if a macOS release keeps it) | JPEGExitGapTests.swift:90 |
| 18 | JPEGExit.swift:58-59 | a progressive candidate passes the scrubber's check and is `jpeg:scan:progressive` | JPEGScanVerifierTests.swift:533 | none | ImageIO progressive encode of the approved canvas | JPEGExitGapTests.swift:132 |
| 19 | JPEGExit.swift:117 | skip layouts ignore the fourth byte | JPEGExitTests.swift:183 | assert | That test seals skip layouts drawn by Core Graphics; raw bytes with pad 0 under colour 0x80 pin that the pad is not read as alpha | JPEGExitGapTests.swift:112 |
| 20 | JPEGExit.swift:33 | the refusal's text names only the kind | JPEGExitTests.swift:586 | none | Compare `description` with the fixed sentence | JPEGExitGapTests.swift:35 |
| 21 | JPEGScanVerifier.swift:363 | Ss, Se, Ah or Al outside baseline is `notBaseline` | JPEGScanVerifierTests.swift:329 | defensive | The scrubber's `isValidScanHeader` refuses these first, so `verify` returns `notClean` (that test shows it for Se 62) | kept |
| 22 | JPEGScanVerifier.swift:185 | SOS before any frame | JPEGScanVerifierTests.swift:343 | defensive | The scrubber's check flags `missingFrame` first, so `verify` stops at `notClean` | kept |
| 23 | JPEGScanVerifier.swift:189 | any other marker before the scan | JPEGScanVerifierTests.swift:343 | defensive | The scrubber flags APP1, APP3 to APP15 and COM first; other markers never get a length | kept |
| 24 | JPEGScanVerifier.swift:150 | segment header past the end or not FF | JPEGScanVerifierTests.swift:343 | defensive | The scrubber's walk refuses a short or broken header first | kept |
| 25 | JPEGScanVerifier.swift:154 | length below 2 or past the end | JPEGScanVerifierTests.swift:343 | defensive | Same: the scrubber's walk refuses it first | kept |
| 26 | JPEGScanVerifier.swift:273 | bit reader reaches the end of the buffer | JPEGScanVerifierTests.swift:185 | defensive | A file the check passes ends in FF D9, so the reader stops at a marker first | kept |
| 27 | JPEGScanVerifier.swift:303 | `markerError` with the reader not stopped | JPEGScanVerifierTests.swift:185 | defensive | Every caller runs out of bits only at a marker, which sets `stopped` | kept |
| 28 | JPEGScanVerifier.swift:335 | the slow loop ends with no match and no early `badCode` | JPEGScanVerifierTests.swift:174 | defensive | For a canonical table, :333 fires at the latest at the longest length | kept |
| 29 | JPEGExit.swift:57 | the stripped file fails the scrubber's check | JPEGExitTests.swift:586 | defensive | `strip` runs the same check on its own output and throws (MetadataScrubJPEG.swift:91-94), so :56 fires first | kept |
| 30 | JPEGExit.swift:60 | the walk throws something other than `ScanError` | JPEGExitTests.swift:158 | defensive | `verify` throws only `ScanError` | kept |
| 31 | JPEGExit.swift:63 | the reference encode or its strip fails | JPEGExitTests.swift:103 | defensive | An approved canvas always encodes; the strip of ImageIO's own file passes | kept |
| 32 | JPEGExit.swift:90 | a 32-bit RGB-layout image with no colour space | JPEGExitTests.swift:318 | defensive | Core Graphics gives every such image a space | kept |
| 33 | JPEGExit.swift:120 | an alpha layout other than the four approved ones | JPEGExitTests.swift:318 | defensive | `isApprovedCanvas` at :87-88 refuses it first | kept |
| 34 | JPEGExit.swift:128 | a 16-bit byte order on an 8-bit, 32-bpp canvas | JPEGExitTests.swift:438 | defensive | `CGImage` refuses to build one (checked with a probe) | kept |
| 35 | JPEGExit.swift:130 | no provider, or a provider with no data | JPEGExitTests.swift:549 | defensive | A `CGImage` built from bytes always has both | kept |
| 36 | JPEGExit.swift:132 | bytes per row below w x 4, or data shorter than the rows | JPEGExitTests.swift:549 | defensive | `CGImage` refuses to build one (checked with a probe) | kept |
| 37 | JPEGExit.swift:156 | ImageIO has no JPEG destination | JPEGExitTests.swift:103 | defensive | `public.jpeg` is always available on macOS | kept |
| 38 | JPEGExit.swift:161 | ImageIO finalize fails | JPEGExitTests.swift:103 | defensive | An approved canvas always finalizes | kept |

Rows 1, 2 and 10 share one test function; row 8 and row 9 share one. All offsets the new tests assert were computed by hand from the fixture bytes and matched the verifier's.

Out of scope here and owned elsewhere: `sealJPEG` at ImageEncoder.swift:125-130 refuses when the sealed bytes differ from a second seal (`sealed != checked`, the E14 row in [test-gaps-image-io.md](test-gaps-image-io.md), line 131).

## Follow-ups

1. Rows 21 to 28 are defense in depth behind the scrubber's check. If `MetadataScrubJPEG` ever stops checking scan headers or segment lengths, these guards become the only gate, and each needs a test then. A direct `walkSegments` test that skips the check would pin them now, at the cost of testing an internal entry point.
2. Rows 34 and 36 rely on Core Graphics refusing a malformed `CGImage`. A probe test that asserts `CGImage(...) == nil` for those layouts would warn if a macOS release relaxes that.
3. The mutation fuzz at JPEGExitTests.swift:613 is not counted above; it drives many of these branches at random and asserts only that the exit is never looser than the old gates.
4. No production change is implied. Every row closed here is a missing test, and every refusal kind and offset read correctly.
