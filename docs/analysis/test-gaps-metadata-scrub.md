# Test gaps in MetadataScrubJPEG and MetadataScrubPNG

Advisory, read-only. Sources: `Sources/CheapshotPortable/Redact/MetadataScrubJPEG.swift` (493 lines)
and `Sources/CheapshotPortable/Redact/MetadataScrubPNG.swift` (384 lines), at origin/main `df614ee7`; line cites are anchored at this branch's base `2fa5326`, where no cited file differs.
Tests were found by grepping `Tests/` for `MetadataScrub`, then read to the cited lines: the two
portable suites `Tests/CheapshotPortableTests/MetadataScrubJPEGTests.swift` and
`Tests/CheapshotPortableTests/MetadataScrubPNGTests.swift` aside, the secondary suites
(`FlatPDFCheckTests`, `FlatPDFWriterTests`, `JPEGScanVerifierTests`, `ImageEncoderTests`,
`JPEGExitTests`, `PNGStreamTests`) drive `strip` and `check` over ImageIO's own encodes, so they
re-run the happy-path walk arms the portable suites pin. One exception adds a branch:
`Tests/CheapshotPortableTests/FlatPDFWriterTests.swift:209-210` pins the text of
`FlatPDFWriter.WriteError.badJPEG(page: 0, .notJPEG)`, which embeds the JPEG `.notJPEG`
description. `JPEGExitTests.testMutationFuzzIsNeverLooserThanTheOldGates`
(`Tests/CheapshotCoreTests/JPEGExitTests.swift:613`) mutates real encodes at random and may touch
a walk arm by chance, but asserts nothing about which, so it is not counted as covering any branch
below. No test was written and no source was changed.

## Summary

The two portable suites reach almost every decision branch of the JPEG segment walker and the PNG
chunk dropper: both strip paths and both check paths, every throw of `walk` and `walkPNG`, every
table, header, ICC and position rule, and both rule-16 self-checks, in each direction.

The gaps are eleven, and none of them changes what a strip keeps:

1. Six of the eight `ScrubError.description` arms in the JPEG file (only `.unsupportedMarker` and,
   through `FlatPDFWriterTests`, `.notJPEG` are stringified by a test) and five of the six in the PNG
   file (only `.structure` is).
2. The two "total function" fallback catches: `Sources/CheapshotPortable/Redact/MetadataScrubJPEG.swift:117-118`
   and `Sources/CheapshotPortable/Redact/MetadataScrubPNG.swift:160-162`. Each walk only ever throws
   its own error type, so the generic catch is unreachable by construction.
3. Two short-circuit sides in the JPEG walk: the nil side of `payload.first ?? 0` for a zero-length
   SOS, and the `< 6` side of the SOF payload-count ternary.
4. Two helper conjuncts in `frameComponentIDs` that `walk`'s own length check already guarantees, so
   only a direct call could exercise them.
5. The per-chunk loop of `isOneICCProfile`, dead while `maxICCChunks` is 1.
6. The empty-name arm of the PNG `Violation.description` ternary.
7. The second-byte arm of the JPEG SOI guard: no case feeds `FF` followed by a byte other than `D8`.

As the code stands the risk is a regression no test would catch in a string or a redundant guard;
no gap is a decision the redactor makes about which bytes survive.

## Branches covered

JPEG, `Sources/CheapshotPortable/Redact/MetadataScrubJPEG.swift`. Tests are
`Tests/CheapshotPortableTests/MetadataScrubJPEGTests.swift` unless stated.

| Source branch | What it does | Test that reaches it |
|---|---|---|
| `:166` false (count, first byte; second byte untested) | SOI guard: `notJPEG` | `:200`, `:201` (count), `:202` (first byte); no case has `FF` then a non-`D8` byte |
| `:182` false | data ends between segments: `missingEOI` | `:203`, `:210` to `:213` |
| `:183` false | non-FF byte where a marker belongs: `malformed` | `:334` to `:340` |
| `:188`, `:189` false, `:195` both | fill bytes advance one at a time; a fill run is a dropped `.structure` piece; cut after the FF is `truncated` | `:315` to `:331`, `:519` to `:533`, `:208` |
| `:199` to `:205` | EOI: `missingFrame`, no-scan `malformed`, kept piece, `trailingBytes` | `:214`, `:215`, `:218`, `:235` to `:249` |
| `:206` | second SOI is a second image | `:253` to `:268` |
| `:208` | RSTn and FF 00 in segment space are `malformed` | `:224`, `:225` |
| `:215` both | allowlist: unknown markers throw, known ones continue | `:361` to `:377` |
| `:219`, `:221`, `:223` | length field: cut, under 2, past the end | `:204` to `:209`, `:210`, `:423` |
| `:227` to `:230` | APP0: JFIF kept right after SOI; `nil`-and-late, `thumbnail`, and `segment` verdicts | `:173` to `:193`, `:272` to `:283`, `:287` to `:299`, `:437` to `:451` |
| `:231` to `:239` | APP2: ICC chunk kept before the frame; bad header, non-ICC and after-frame APP2 dropped | `:303` to `:311`, `:453` to `:468` |
| `:240` | APP1, APP3 to APP15 and COM always dropped | `:173` to `:193`, `:344` to `:357` |
| `:242` to `:247` | DQT kept when the payload parses and ids are fresh across the file | `:428` to `:431`, `:551` to `:560` |
| `:248` to `:253` | DHT kept; per-run pair rule and `maxDHTTables` file cap | `:511` to `:514`, `:563` to `:586` |
| `:254` to `:258` | DRI kept, wrong length and second DRI refused | `:223`, `:739` to `:751` |
| `:259` to `:273` | SOS: kept with its scan; before the frame; Ns 0 and 5; length mismatch; `maxScans`; new run resets DHT | `:480` to `:486`, `:221`, `:754` to `:762`, `:511` to `:514` |
| `:274` to `:287` | SOF0 and SOF2 kept; two frames; `keepingICC: false` and set-failure drop the chunks; Nf 0; length mismatch; field bounds | `:589` to `:594`, `:216`, `:692` to `:721`, `:626` to `:687`, `:488`, `:219`, `:837` to `:860` |
| `:86` to `:89` | strip copies kept pieces, skips dropped ones; a Data slice re-indexes | `:173` to `:193` |
| `:92` to `:94` | rule 16: a checker that objects makes strip throw | `:384` to `:395` |
| `:115`, `:122` to `:126` | check catches a ScrubError and turns dropped pieces plus the failure into violations | `:229`, `:239`, `:248` |
| `:297` to `:311` | endOfScan: data bytes, stuffed zero and RSTn, fill FF, marker return, both `missingEOI` ends | `:315` to `:331`, `:135`, `:210`, `:211` |
| `:319` to `:324` | isKnownSegment: three true arms and the false arm | `:361` to `:377`, `:303` to `:311`, `:192` |
| `:335` to `:348` | dqtTableIDs: empty, Pq, Tq, in-segment repeat, cut table, zero quantizer, valid | `:401` to `:431`, `:494` to `:515`, `:599` to `:621` |
| `:357` to `:383` | dhtTablePairs: empty, Tc, Th, in-segment repeat, cut counts, missing symbols, over 256, repeated symbol, valid | `:401` to `:431`, `:494` to `:515`, `:864` to `:880` |
| `:389` to `:393` | iccChunkHeader: identifier, short payloads, sequence 0, sequence past count, valid | `:303` to `:311`, `:459` to `:468` |
| `:404` to `:413` | isOneICCProfile: no chunks true; count cap; chunk-count mismatch; size bounds; declared size; `acsp`; kept profile | `:125`, `:633` to `:651`, `:667` to `:674` |
| `:420` to `:432` | frameComponentIDs: precision 12, Nf 5, H and V out of range, Tq 4, duplicate id, valid 1 to 4 components | `:837` to `:860` |
| `:443` to `:457` | isValidScanHeader: bad selector, repeat, Td, Ta, all six baseline field rejects, DC and AC and refinement progressive rules and accepts | `:764` to `:789`, `:795` to `:833` |
| `:467` to `:473` | app0Verdict: JFXX, no identifier, short, inline thumbnail, extra bytes, plain JFIF | `:272` to `:299` |
| `:476` to `:485` | violation(for:) maps all eight error cases (seven arms; `.truncated` and `.malformed` share one) to kinds and offsets | `:229`, `:239`, `:257`, `:370`, `:990` to `:995` |
| `:490` to `:492` | hex pads one-digit codes, leaves two-digit codes | `:997`, `:998` |
| `:53` | Violation.description carries kind, marker and offset | `:997`, `:684` to `:686` |
| `:58` to `:73` | both public strip overloads and the keepingICC forward | `:384` to `:395`, `:692` to `:721`, `:905` |
| `:103`, `:111` | both public check overloads | `:982` to `:999`, `:726` to `:735` |

PNG, `Sources/CheapshotPortable/Redact/MetadataScrubPNG.swift`. Tests are
`Tests/CheapshotPortableTests/MetadataScrubPNGTests.swift`.

| Source branch | What it does | Test that reaches it |
|---|---|---|
| `:205` to `:207` | signature guard: `notPNG` | `:248` to `:254` |
| `:216`, `:219`, `:223` | truncated: fixed 12 bytes missing, length over the cap, length past the end | `:188` to `:192`, `:173` to `:176`, `:164` to `:169` |
| `:228` to `:229` | a type that is not four ASCII letters is a `structure` failure | `:117` to `:121` |
| `:237` to `:238` | CRC verified for every chunk, kept or not, including IEND | `:123` to `:140` |
| `:242` to `:250` | IHDR must be first, 13 bytes of legal values | `:202` to `:209`, `:226` to `:235`, `:307` to `:319` |
| `:251` to `:252` | a second IHDR is refused | `:237` to `:240` |
| `:258` to `:264` | IDAT run: consecutive only; a non-IDAT ends the run; a late IDAT is refused | `:431` to `:437`, `:335` to `:336`, `:262` |
| `:268` to `:278` | sRGB once, before IDAT, with its exact length and value | `:326` to `:337`, `:290` to `:305` |
| `:283` to `:296` | IEND: empty, after an IDAT, ends exactly at the data; otherwise `trailingBytes` | `:242` to `:245`, `:212` to `:214`, `:142` to `:161` |
| `:301` to `:305` | end without IEND: no IHDR, or no IEND | `:194` to `:199`, `:216` to `:219` |
| `:126` to `:137` | strip: keep, `refused`, `refusedWithoutSRGB` with and without sRGB, unknown critical throws, ancillary drops | `:90` to `:101`, `:412` to `:428`, `:342` to `:382`, `:110` to `:115`, `:103` to `:108` |
| `:141` to `:147` | rule 16: output that fails check throws | `:256` to `:281` |
| `:157` to `:165` | check: walk failure becomes one named violation; else per-chunk `notAllowed` | `:169` to `:181`, `:96` to `:98` |
| `:311` to `:314` | chunkLength caps at 2^31 - 1 before the Int conversion, at any slice start | `:183` to `:186` |
| `:330` to `:342` | Header: 13-byte check, width and height ranges, colour-type and depth pairs, palette refusal, method bytes, interlace | `:226` to `:235`, `:307` to `:319` |
| `:348` to `:357` | ancillaryProblem: sRGB length and intent, both conjuncts; default "no rule" | `:290` to `:305`, `:323` |
| `:360` to `:362` | isASCIILetter: uppercase, lowercase, non-letter | `:117` to `:121`, `:56` |
| `:368` to `:373` | crc32: empty, known vectors, a slice that starts off zero | `:474` to `:481` |

## Branches with no test

| Source branch | Why no test reaches it |
|---|---|
| `Sources/CheapshotPortable/Redact/MetadataScrubJPEG.swift:38-43` | Six `ScrubError.description` arms: `.missingEOI`, `.missingFrame`, `.truncated`, `.malformed`, `.secondImage`, `.trailingBytes`. The suite asserts these cases by equality (`Tests/CheapshotPortableTests/MetadataScrubJPEGTests.swift:196` to `:231`, `:253` to `:268`), which never builds the string; `.unsupportedMarker` at `:44` is described at `:998`, and `.notJPEG` at `:37` through `Tests/CheapshotPortableTests/FlatPDFWriterTests.swift:209-210`. |
| `Sources/CheapshotPortable/Redact/MetadataScrubJPEG.swift:166` | The SOI guard's `b[1] == 0xD8` conjunct. `Tests/CheapshotPortableTests/MetadataScrubJPEGTests.swift:200` and `:201` fail on the count, `:202` on the first byte. Still refused as `notJPEG` either way. |
| `Sources/CheapshotPortable/Redact/MetadataScrubJPEG.swift:117-118` | check's non-ScrubError catch. `walk` only throws `ScrubError`, so no input can take it; it is a totality fallback, not a decision. |
| `Sources/CheapshotPortable/Redact/MetadataScrubJPEG.swift:262` | The nil side of `payload.first ?? 0`: no fixture gives SOS an empty payload (length 2). Every SOS test carries at least the Ns byte (`:482`, `:485`, `:221`). |
| `Sources/CheapshotPortable/Redact/MetadataScrubJPEG.swift:282` | The false side of `payload.count >= 6`: the shortest SOF fixture has a 6-byte payload (`:488`), so `nf` is always read from `payload[5]` and the `: 0` branch never runs. |
| `Sources/CheapshotPortable/Redact/MetadataScrubJPEG.swift:406-407` | `isOneICCProfile`'s per-chunk loop return. `:405` requires the first chunk's declared count to be at most `maxICCChunks` (1, `:157`) and to equal the number of chunks, so only a single chunk declaring `count` 1 gets past it; `iccChunkHeader` already enforces `1 <= sequence <= count` (`:389-394`), so that chunk has `sequence` 1 and the loop body never fires. A lone chunk declaring 1 of 2 fails at `:405`, not in the loop. Dead while the constant is 1. |
| `Sources/CheapshotPortable/Redact/MetadataScrubJPEG.swift:422` | `frameComponentIDs`' `p.count >= 6` false conjunct. `walk` checked `length == 8 + 3 * nf` with `nf >= 1` at `:283`, so a payload reaching here is 9 bytes or more; only a direct call takes the false side, and no test calls the helper. |
| `Sources/CheapshotPortable/Redact/MetadataScrubJPEG.swift:424` | `frameComponentIDs`' `p.count == 6 + 3 * nf` false conjunct. Same reason: `walk` guarantees the equality before calling. |
| `Sources/CheapshotPortable/Redact/MetadataScrubPNG.swift:38-41`, `:43-44` | Five `ScrubError.description` arms: `.notPNG`, `.truncated`, `.badCRC`, `.trailingBytes`, `.unknownCriticalChunk`. `assertStripThrows` compares them as values (`Tests/CheapshotPortableTests/MetadataScrubPNGTests.swift:76` to `:80`); only `.structure` at `:42` is stringified, at `:376` and `:395`. |
| `Sources/CheapshotPortable/Redact/MetadataScrubPNG.swift:58` | `Violation.description`'s empty-name arm. Every violation the tests describe carries a chunk name (`:399` is `structure:IHDR`; the rule-16 join at `Sources/CheapshotPortable/Redact/MetadataScrubPNG.swift:144-145` only sees `notAllowed` names). The `chunk: ""` cases, `truncated` and `notPNG`, are compared through the `kinds()` helper (`:84-86`) as `"truncated:"` at `:169` and `"notPNG:"` at `:252`, never printed. |
| `Sources/CheapshotPortable/Redact/MetadataScrubPNG.swift:160-162` | check's non-WalkFailure catch. `walk` only throws `WalkFailure`, so no input can take it. |

## Follow-ups

All six named tests, and the one extra case in item 7, are additive to the two existing portable suites; none needs a source change.

1. `testScrubErrorDescriptionsJPEG`, in `MetadataScrubJPEGTests`: call `.description` on the six
   unprinted cases and pin each string, beside the existing `:998` pin. Covers
   `Sources/CheapshotPortable/Redact/MetadataScrubJPEG.swift:38-43`.
2. `testZeroLengthSOSThrows`, in `MetadataScrubJPEGTests`: `J.soi + J.sof() + J.seg(0xDA, []) +
   J.eoi` (the frame must come first, or `:260` throws `.missingFrame` before the payload is read),
   assert `.malformed` at the SOS. Covers `:262`.
3. `testShortFramePayloadThrows`, in `MetadataScrubJPEGTests`: `J.soi + J.seg(0xC0, [8, 0, 16]) +
   J.eoi` (a 3-byte payload), assert `.malformed` at the SOF. Covers `:282`.
4. `testFrameComponentIDGuardsOnRawSlices`, in `MetadataScrubJPEGTests`: call
   `S.frameComponentIDs` directly (it is internal, and `@testable` already imports it, as the
   constants are at `:576`) with a 5-byte slice and with a 9-byte slice whose Nf says 2, asserting
   nil both times. Covers `:422` and `:424`.
5. `testScrubErrorDescriptionsPNG` and `testViolationDescriptionWithoutChunkName`, in
   `MetadataScrubPNGTests`: stringify the five unprinted `ScrubError` arms, and build
   `MetadataScrubPNG.Violation(kind: "truncated", chunk: "", offset: 8)` directly and assert
   `"truncated at byte 8"` (the memberwise init is internal, reachable under `@testable`, as at
   `MetadataScrubJPEGTests.swift:391`). Covers `Sources/CheapshotPortable/Redact/MetadataScrubPNG.swift:38-44`
   and `:58`.
7. Add `("FF then not D8", [0xFF, 0x00] + J.body, .notJPEG)` to the cases list at
   `MetadataScrubJPEGTests.swift:199-203`. Covers the second-byte arm of `:166`.
8. Leave the three by-construction fallbacks (JPEG `:117-118` and `:406-407`, PNG `:160-162`)
   without tests, as the masker doc's item 6 does: the first and last are unreachable while `walk`
   throws only its own type, and the middle is unreachable while `maxICCChunks` is 1. A test seam
   would cost more than the pin it adds; the existing count pins at `:667` and `:576` do bound the
   constants they depend on.
