# Advisory review: PR #76, JPEGScanVerifier (CHE-145)

Reviewed commit: `c0888af4378588432ee3b5a4c58570732c9a2e03`, "redact: JPEGScanVerifier refuses any byte a baseline scan does not need (CHE-145) (#76)", 2026-11-29.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the commit and the current tree, which are identical for both source files (`git diff c0888af HEAD` is empty for them).

## Summary

PR #76 adds `Sources/CheapshotPortable/Redact/JPEGScanVerifier.swift` (471 lines) and `Tests/CheapshotPortableTests/JPEGScanVerifierTests.swift` (621 lines), plus a suite floor in `scripts/check-redact-portable-tests.sh`. The verifier is a second gate after `MetadataScrubJPEG.check`: it walks a baseline JPEG's single scan, decodes every MCU's Huffman symbols, checks restart markers, byte padding, table use and EOI, and refuses anything that is not part of the picture. Its stated goal is to catch appended bytes and text-only "scans" that the segment scrubber cannot see.

Nothing calls it yet. A grep of `Sources/` finds only the declaration at `Sources/CheapshotPortable/Redact/JPEGScanVerifier.swift:45`, which the file header also says (`JPEGScanVerifier.swift:6`).

Overall the walk is sound for the scope it states. I found no path that accepts extra bytes, no trap reachable through `verify` today, and no integer overflow. That trap-free result rests on `MetadataScrubJPEG.check` running first (`JPEGScanVerifier.swift:129-131`), not on the language: the reads go through an `UnsafeBufferPointer`, which release builds do not bounds-check (risk 2). The real risks are two: the verifier's segment parsing leans entirely on checks made by `MetadataScrubJPEG`, and the APP2/ICC refusal makes it reject every stripped gray ImageIO encode, so it cannot be wired in as-is.

## Correctness risks

1. **ICC/APP2 refusal versus what `strip` actually returns.** The verifier refuses any APP2 (`JPEGScanVerifier.swift:160-161`), while `MetadataScrubJPEG` keeps one whole ICC profile and `check` accepts it (`Sources/CheapshotPortable/Redact/MetadataScrubJPEG.swift:374-385`). ImageIO writes an ICC profile into every gray encode, so `strip` then `verify` refuses every gray file. The corpus test walks each file with APP2 removed by a test-only helper (`Tests/CheapshotPortableTests/JPEGScanVerifierTests.swift:412-421`) and asserts the refusal with it (`JPEGScanVerifierTests.swift:466-471`), and nothing in `Sources/` removes APP2. The header documents the problem (`JPEGScanVerifier.swift:27-32`). Severity: wiring blocker, not a defect in the walk.

2. **Segment parsing has no local bounds checks and depends on every scrubber check staying as it is.** `walkSegments` guards only `i + 4 <= b.count` and `length >= 2, end <= b.count` (`JPEGScanVerifier.swift:150-154`), then reads SOF0 fields at `b[p + 1]` through `b[p + 5]` and `3 * nf` component bytes (`JPEGScanVerifier.swift:175-180`), 16 Huffman counts and `total` symbols (`JPEGScanVerifier.swift:219-222`), and the SOS payload up to `p + 3 + 2 * ns` (`JPEGScanVerifier.swift:360-362`). Those reads are in bounds only because the scrubber enforces the frame length (`MetadataScrubJPEG.swift:255`), the DHT counts and symbols (`MetadataScrubJPEG.swift:341-344`), the SOS length and `Ns` (`MetadataScrubJPEG.swift:237`), precision 8 and sampling 1 to 4 (`MetadataScrubJPEG.swift:393-400`), and `Nf` 1 to 4 (`MetadataScrubJPEG.swift:395`). The reads go through an `UnsafeBufferPointer<UInt8>` (`JPEGScanVerifier.swift:133, 143`), whose element and range subscripts are bounds-checked only in debug builds, and the CLI builds with `swift build -c release` (`Makefile:3`). So a future loosening of any one of those checks does more than read bytes from the next segment: for a segment near the end of the file, such as a DHT whose counts add up to more than its payload, `b[k + L]` and `Array(b[s..<(s + total)])` (`JPEGScanVerifier.swift:219, 222`) can read past the end of the buffer. In a release build that is a silent out-of-bounds read, not a trap, and the debug test runs would trap instead, so the tests would not show the release behavior. Not reachable today, because `check` runs first (`JPEGScanVerifier.swift:129-131`), but it makes follow-up 3 more urgent than "fragile by construction" suggests.

3. **`max()!` is the one force unwrap that traps if the scrubber's guarantees change.** Four of the five sites are guarded locally, in the same function: `scanComponents[0]` (`JPEGScanVerifier.swift:390`) by `scanComponents.count == ns` (`JPEGScanVerifier.swift:367`), and the `dht[...]!` unwraps in the single-component and interleaved branches (`JPEGScanVerifier.swift:392, 396`) by the `missingTable` check (`JPEGScanVerifier.swift:374`). A scrubber change cannot break those. Only `frame.components.map { $0.h }.max()!` and its `v` twin (`JPEGScanVerifier.swift:385`) rely on the scrubber: they trap only if `Nf == 0` and `Ns == 0` both get through, since then the checks at `JPEGScanVerifier.swift:367, 373, 374` all pass vacuously. Today the scrubber stops that with `nf >= 1` (`MetadataScrubJPEG.swift:255`) and `Ns` 1 to 4 (`MetadataScrubJPEG.swift:237`). A refusal path that traps would abort the lane instead of failing closed, so follow-up 3 needs a guard here and not at the other four.

4. **Error precedence: `.padding` is checked before `.extraData` (minor).** `finishByte` checks the partial byte for 1-bits before it throws the leftover-whole-byte error (`JPEGScanVerifier.swift:347-350`). Bytes appended after an encoder's 1-bit padding still get `.extraData`, as the trailing-text tests pin (`JPEGScanVerifierTests.swift:167-171, 478-484`); only a file whose padding bits are also wrong reports `.padding` first, which is a true padding fault. Both refuse, so no byte leaks; a caller that branches on `ScanError.Kind` sees the first fault, not every fault. The tamper sweep only asserts refusal (`JPEGScanVerifierTests.swift:562, 586`), so it cannot catch a kind change.

5. **Sampling factors and component ids are taken as raw nibbles and bytes.** `Component` stores `h` and `v` as the two nibbles of the sampling byte (`JPEGScanVerifier.swift:179`), and `hmax`/`vmax` feed the MCU formula (`JPEGScanVerifier.swift:385-397`). The 1 to 4 bound is enforced only by the scrubber (`MetadataScrubJPEG.swift:400`). If a sampling factor of 0 or above 4 ever reached the walk, the MCU count would be wrong, and with it every refusal offset. Same coupling family as risk 2.

6. **Table contents remain free channels, by design.** DQT values, DHT code lengths and symbol order, and coefficient values are bounded but not compared with ImageIO's (`JPEGScanVerifier.swift:34-44`). A pass therefore proves "no appended or out-of-structure bytes", not "no extra bytes". The lane must not treat it as the latter. The header says this correctly (`JPEGScanVerifier.swift:34-37`).

7. **The ZRL rule is stricter than T.81.** A ZRL that runs to coefficient 63 with no following coefficient is refused (`JPEGScanVerifier.swift:456-469`). That encoding is legal; it is only unusual, and ImageIO does not write it. Refusing is safe for the current scope (our own encoder), but it would reject some third-party baseline files.

8. **The APP0 pinning is measured, not specified.** `jfifAPP0Payload` (`JPEGScanVerifier.swift:117-118`) is a constant measured across 140 ImageIO encodes, and the header says the lane must re-measure it on its own canvas before wiring the verifier in (`JPEGScanVerifier.swift:116`). If ImageIO changes its JFIF version, units or density, every file is refused. That is fail-closed, but it is a hard dependency on an unstated encoder constant.

9. **Integer overflow: checked, none found.** Lengths are 16-bit (`JPEGScanVerifier.swift:152`) and offsets are `Int`, so `i + 2 + length` cannot overflow on any supported 64-bit platform. `width * c.h` is at most 65535 * 4 = 262140, and since a component's `h` and `v` never exceed `hmax` and `vmax`, the largest MCU product is 8192 * 8192, about 6.7e7 (`JPEGScanVerifier.swift:391, 394`). `1 << L` peaks at 65536 (`JPEGScanVerifier.swift:238`), and `UInt16(L << 8) | symbol` fits a `UInt16` (`JPEGScanVerifier.swift:247`). A tiny file that names 65535x65535 does not cost a long loop, but not because the first MCU fails: the walk (`JPEGScanVerifier.swift:402-424`) keeps decoding while scan bytes remain and refuses with `.truncatedScan` when they run out. Every block takes at least 2 bits (a 1-bit DC code and a 1-bit end-of-block), so the loop runs at most about 4 MCUs per scan byte, bounded by the file's size whatever the frame claims.

10. **`offsetBack` assumes the byte before the scan start is not a stuffed pair.** It treats any `FF 00` as one data byte (`JPEGScanVerifier.swift:293-299`). The SOS header's last byte is `Ah << 4 | Al`, pinned to 0 (`JPEGScanVerifier.swift:362`), so `b[scanStart - 1]` is `0x00` and `b[scanStart - 2]` is `Se`, which is 63. No false stuffed pair can sit across the boundary. Safe, but it depends on the pinned baseline scan header.

## Test gaps

1. **`.badFrame` has no test.** The kind is declared (`JPEGScanVerifier.swift:61`) and thrown for width or height 0 (`JPEGScanVerifier.swift:176`), but no fixture builds a zero-dimension frame.

2. **`.unexpectedSegment` has no test.** It is the backstop for a marker the walk does not expect (`JPEGScanVerifier.swift:150, 154, 189`), and `check` makes it unreachable today. No test pins that it stays a refusal if `check` changes.

3. **Multi-table segments are untested by hand.** The DQT loop `k += 65` (`JPEGScanVerifier.swift:164`) and the DHT loop over several tables (`JPEGScanVerifier.swift:167-171`) are only exercised by real ImageIO encodes on macOS. The hand-built helpers build one table per segment (`JPEGScanVerifierTests.swift:31, 34`).

4. **A DRI interval above 1 with markers actually due is untested.** The tests use DRI 1 with markers and DRI 4 or 9 with none (`JPEGScanVerifierTests.swift:126-131`). A DRI 2 over four MCUs with a marker after MCU 2 is not covered by hand, so off macOS the `mcu % restartInterval` branch (`JPEGScanVerifier.swift:405`) is only tested at interval 1. On macOS the real encode with DRI 3 covers it (`JPEGScanVerifierTests.swift:451-453, 499-509`).

5. **Restart index cycling past D7 is untested.** The modulo is at `JPEGScanVerifier.swift:412`; every fixture has at most three restart markers (`JPEGScanVerifierTests.swift:126`).

6. **Padding before a restart marker is untested.** `finishByte(whole: .restartMissing)` (`JPEGScanVerifier.swift:406`) has a `.padding` path, but only the EOI padding case is tested (`JPEGScanVerifierTests.swift:180-183`).

7. **A restart marker before the first MCU is untested.** That is the `markerError()` path with `restartMisplaced` at the MCU-start check (`JPEGScanVerifier.swift:421-422`). The tests cover a marker mid-MCU (`JPEGScanVerifierTests.swift:231-232`) but not one before MCU 0.

8. **Long Huffman codes are untested off macOS.** Every hand-built table has `maxLength` at most 4 (`JPEGScanVerifierTests.swift:282`), under `fastBits` 9, so every accepted hand-built code is matched by the fast path (`JPEGScanVerifier.swift:315-323`). The `for L in 1...t.maxLength` loop (`JPEGScanVerifier.swift:325-334`) runs on Windows and the Simulator only on the way to a `.badCode` refusal; a code longer than 9 bits is matched only in the `#if canImport(ImageIO)` corpus.

9. **The `prefixLimit` refusal is tested only at the longest length.** `JPEGScanVerifier.swift:333` throws `.badCode` when the code is past every longer prefix. The text-as-scan test (`JPEGScanVerifierTests.swift:174-178`) reaches it with one-code tables, where `maxLength` is 1, so an early throw at a length below `maxLength` has no test. The final throw at `JPEGScanVerifier.swift:335` looks unreachable for a canonical table (any code below `first[maxLength]` has a shorter code as its prefix), so it is a backstop.

10. **A non-zero table id that exists is untested positively.** The tests refuse Td 2 (`JPEGScanVerifierTests.swift:330-331`) but never use Td 1 or Ta 1 successfully, so the `selectors[0].td` and `4 + ta` indexing paths (`JPEGScanVerifier.swift:376, 392`) are only exercised with 0.

11. **`Ss != 0` and `Ah/Al != 0` are untested.** Only Se 62 is refused (`JPEGScanVerifierTests.swift:328`), so two of the three pinned scan fields at `JPEGScanVerifier.swift:362` have no fixture.

12. **A missing DC table is untested.** The tests refuse AC table 1 and DQT 1 (`JPEGScanVerifierTests.swift:248-252`) but not DC table 1, so one branch of `JPEGScanVerifier.swift:374` is uncovered.

13. **`byteOfNextBit` and `offsetBack` are untested at a stuffed `FF 00`.** The stuffed-FF fixture is accepted (`JPEGScanVerifierTests.swift:135-138`), not refused, so the offset arithmetic at `JPEGScanVerifier.swift:293-299` is never checked against a stuffed byte before an error.

14. **The tamper sweep only asserts refusal.** It asserts that inserted text, inserted raw bytes and deletions are refused (`JPEGScanVerifierTests.swift:586`), but it only counts accepted bit flips (`JPEGScanVerifierTests.swift:574-577`). A regression that accepts a flipped byte is invisible by design, which is fine for the stated scope but worth knowing.

15. **The suite floor is not tested against the platform split.** The script claims 31 tests on macOS and 22 portable (`scripts/check-redact-portable-tests.sh:16-18`). The count is right today (22 hand-built plus 9 ImageIO-gated), but nothing checks the split when a test is added.

## Follow-ups

1. **Decide the APP2 policy before wiring.** Either drop APP2 from `strip`'s output in the lane, or encode the canvas without a profile, then measure `jfifAPP0Payload` on the lane's own canvas and update the constant. Without this, every gray encode is refused.

2. **Add the missing refusal tests listed above**, in particular `.badFrame`, `.unexpectedSegment`, DRI 2 with a due marker, restart index cycling, restart padding, and a long-code hand-built table. They are cheap and they pin the walk on Windows and the Simulator, where the ImageIO corpus does not run.

3. **Add a local bounds guard to `walkSegments` and `HuffmanTable.parse`**, or write the dependency table in the header: which scrubber check each read relies on, and what happens if it loosens. A one-line `guard` per read is cheaper than trusting a cross-file invariant forever.

4. **Make the refusal kind stable and documented.** If the lane branches on `ScanError.Kind`, decide whether `.padding` may stand in for `.extraData` when both faults are present (risk 4), and whether `.notClean` from the scrubber is reported as the scrubber's own violation or as the verifier's. Today `.notClean` carries the scrubber's first offset (`JPEGScanVerifier.swift:129-131`).

5. **Decide what a refusal does in the lane.** The header says the lane picks the action (`JPEGScanVerifier.swift:6-7`). Fail closed, or re-encode from the approved canvas; either way the policy belongs in the lane, not in the verifier.

6. **Consider comparing DQT and DHT contents with ImageIO's** if the lane ever needs more than "bounded free channels". That is a larger change and not needed for the current threat model.

7. **Relax the ZRL-to-end refusal only if a non-ImageIO encoder is ever verified.** Until then, keeping it strict is the safer side.

8. **Keep the floor in `scripts/check-redact-portable-tests.sh` in step with the test split.** It is correct at 22 today, but a new ImageIO-gated test needs the floor left alone and a new portable test needs it raised.

## Verdict

sound with follow-ups.

The walk refuses every byte it should, the decode and restart logic are correct for baseline ImageIO output, and the arithmetic is overflow-free. The follow-ups are the APP2 wiring policy, the scrubber coupling guards, and the missing refusal tests; none of them is a defect that lets extra bytes through today.
