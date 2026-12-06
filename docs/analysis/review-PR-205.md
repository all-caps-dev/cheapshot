# Advisory review: PR #205, the flat PDF check and the JPEG scrubber (CHE-416, CHE-425)

Reviewed commit: `43c8bde0`, "portable: flat PDF check reads hex names, own /Type and the file tail; scrubbed images only (CHE-416, CHE-425) (#205)", 2026-12-05.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the squash commit `43c8bde0`, its parent `43c8bde0~1`, and the current tree at origin/main `6f0ac742`. The line numbers below hold at the current tree; a later commit (#208, CHE-360) expanded one comment in `FlatPDFCheck.swift` and one test comment, which shifts no line cited here. Filtered run on this tree: `swift build` passed, and `swift test --filter 'FlatPDFCheckTests|FlatPDFWriterTests|MetadataScrubJPEGTests|JPEGScanVerifierTests'` executed 124 tests with 0 failures at 2026-12-06T06:26Z. The full suite was not run.

## Summary

PR #205 hardens two fail-closed gates. `FlatPDFCheck` now (a) forbids `/Outlines`, `/A`, `/URI`, `/Launch` and `/ID` (`FlatPDFCheck.swift:51-53`), (b) decodes closed hex strings and name-scans their bytes (`FlatPDFCheck.swift:433-452`), (c) requires the file to end with `xref`, `trailer`, `startxref` and one number before `%%EOF` (`FlatPDFCheck.swift:174-181`, `:246`), (d) counts a catalog or page only as an object's own top-level `/Type` (`FlatPDFCheck.swift:249-259`), (e) treats a stream object that is not exactly one dictionary as filtered (`FlatPDFCheck.swift:331-343`), and (f) skips an image body only when `MetadataScrubJPEG.check(keepingICC: false)` is empty (`FlatPDFCheck.swift:228`). `MetadataScrubJPEG` now checks scan headers against the frame type (`MetadataScrubJPEG.swift:443-458`) and lets `check` refuse a kept ICC profile (`MetadataScrubJPEG.swift:111-128`). `FlatPDFWriter` strips page JPEGs with `keepingICC: false` (`FlatPDFWriter.swift:57`).

Both focus questions come out well. The change cannot mask or redact less: every edit adds a violation or refuses more input, and none removes one (risk 1). It still fails open in the ways the CHANGELOG already names (the startxref offset and xref table are trusted, names are a denylist, entropy data is not inspected), and one of those is not pinned by a test (risk 2). The new tests pin the named cases well. The gaps are a fabricated tail, a progressive image body in the PDF check, and a few metadata shapes in the image-body path (Test gaps).

## Correctness risks

1. **Reduction direction: none found, and it is structural.** Every change is additive in violations.
   - `forbiddenNames` only gains entries (`FlatPDFCheck.swift:51-53`).
   - `scanNames` keeps the raw-slash scan and adds a hex decode (`FlatPDFCheck.swift:433-452`). A slash inside a hex string is impossible (a hex string holds only hex digits and white space), and a non-hex byte breaks the hex read so the scan resumes at that byte (`FlatPDFCheck.swift:440`, `:448-450`); no slash is skipped.
   - The tail is an extra AND with `endsWithEOF` (`FlatPDFCheck.swift:107`), not a replacement.
   - `ownType` removes main's `types.insert(value)` for every direct `/Type` and inserts only an object's own top-level `/Type` (`FlatPDFCheck.swift:164`, `:253-259`), so `types` can only lose members, which adds `.incomplete`, never removes it.
   - `streamKind` adds a guard that returns `.filtered` (`FlatPDFCheck.swift:332`), so it can only refuse more.
   - The image body now needs `MetadataScrubJPEG.check` to be empty, which requires SOI, EOI and no metadata, strictly more than the old `FF D8 ... FF D9` pair (`FlatPDFCheck.swift:228`).
   - In `MetadataScrubJPEG`, the baseline branch (`MetadataScrubJPEG.swift:455`) is a subset of the old range check, and the progressive branch (`:456-457`) adds `ns == 1` and `al == ah - 1`; both refuse more. `check(keepingICC: false)` adds `.segment` for a kept ICC (`:121-125`).
   - The writer drops ICC bytes (`FlatPDFWriter.swift:57`), which removes bytes and adds none.
   No path can accept a file or JPEG that main refused.

2. **The tail check is a token sequence, not a check of the xref.** It accepts any `xref` ... `trailer` ... `startxref` and a number before `%%EOF` (`FlatPDFCheck.swift:174-181`, `:246`), and it never reads the startxref number against the `xref` keyword or the xref offsets against the objects (documented at `FlatPDFCheck.swift:44-45`). So a file cut before its xref, with a fabricated tail appended whose offsets point nowhere, passes completeness. The objects are intact in that case, so nothing leaks; the risk is a PDF that may not render. The test at `FlatPDFCheckTests.swift:446-447` covers a cut file with only `%%EOF` appended, not a cut file with a fabricated tail.

3. **The tail check is skipped when the walk stops early.** Both early returns report the tail as seen (`return (skip, types, true)`), as the walk's own comment says (`FlatPDFCheck.swift:145-146`; the early returns are at `:169-172` and `:216-220`), so a file with a literal string or a bad stream length is not also judged on its tail. It still fails on the earlier violation, so this is not an acceptance path; it only changes which violations are reported. No test pins that a file with a clean catalog and page, a bad stream length and no tail does not report `.incomplete` (it reports only `.badStreamLength`).

4. **The image-body check does not inspect entropy data.** `MetadataScrubJPEG.check` does not read the entropy-coded scan bytes, so a forbidden name that appears in scan data is not flagged and the body is skipped (`FlatPDFCheck.swift:228`, `FlatPDFCheck.swift:36`). This is the same as main (main skipped on `FF D8`/`FF D9`) and is pinned by `FlatPDFCheckTests.swift:186-196`.

5. **`ownType` requires exactly one top-level `/Type`; a duplicated `/Type` contributes nothing.** If an object carries two `/Type` entries, `ownType` returns nil (`FlatPDFCheck.swift:256-257`), and the generic handler reports a violation only for a non-allowed value (`FlatPDFCheck.swift:186-198`). So an object with `/Type /Catalog /Type /Page` is counted as neither, and a file whose only catalog or page has a duplicate `/Type` reports `.incomplete`. That is a refusal, not a leak, and the writer writes exactly one `/Type` per object, so its own output is unaffected.

6. **The verifier's `.notBaseline` spectral check is now shadowed.** `JPEGScanVerifier.verify` runs `MetadataScrubJPEG.check` first (`JPEGScanVerifier.swift:129-131`), and the scrubber now enforces Ss 0 / Se 63 / Ah = Al = 0 for SOF0 (`MetadataScrubJPEG.swift:455`). So the verifier's own Ss/Se/Ah/Al baseline check at `JPEGScanVerifier.swift:362-363` is unreachable for those fields; only its `td <= 1 && ta <= 1` part still fires. The test was updated to expect `.notClean` for Se 62 (`JPEGScanVerifierTests.swift:329-335`), which confirms the shadowing. This is not a leak (the scrubber refuses first), but the verifier's comment and the dead branch should say so.

## Test gaps

1. **A fabricated tail is not tested.** `FlatPDFCheckTests.swift:446-447` covers a cut file with only `%%EOF` appended, and `:452-454` covers a valid incremental update. No test appends `xref`/`trailer`/`startxref`/number to a cut file whose xref offsets are wrong, so neither the documented fail-open nor a future fix is pinned.

2. **A progressive image body is not tested in the PDF check.** The writer accepts SOF2 (`FlatPDFWriter.swift:137`), and `MetadataScrubJPEG` accepts a progressive frame (`MetadataScrubJPEGTests.swift:795-833`; the real ImageIO progressive encode survives `MetadataScrubJPEG.strip` at `JPEGScanVerifierTests.swift:533-539`, where the verifier then refuses it as `.progressive`). But every `FlatPDFWriterTests` page is a baseline JPEG (`FlatPDFWriterTests.swift:15-22`), and `FlatPDFCheckTests.testImageBodyMustBeAJPEGWithNoMetadata` (`FlatPDFCheckTests.swift:211-228`) uses only a baseline `minimalJPEG`. No test proves a progressive page survives the writer and passes `FlatPDFCheck`.

3. **Metadata shapes beyond APP1/COM/ICC are not tested in the image-body path.** `FlatPDFCheckTests.swift:211-228` covers an Exif APP1, a comment and a whole ICC profile. A JFIF APP0 with a thumbnail, a late JFIF APP0, and trailing bytes after EOI all make `MetadataScrubJPEG.check` non-empty (`MetadataScrubJPEG.swift:227-241`, `:467-473`), so they should make `FlatPDFCheck` report `.badImageData`; none is pinned.

4. **A hex string that decodes to a name with `#xx` escapes is not tested.** `FlatPDFCheckTests.swift:399-415` covers plain hex names, white space, a nested hex string, an `ObjStm`, and a name split across a hex string and the following bytes. It does not cover a hex string that decodes to `/J#61vaScript`, which `readName` should decode to `JavaScript` (`FlatPDFCheck.swift:475-483`).

5. **A name split across two hex strings is not tested.** `FlatPDFCheckTests.swift:412-414` pins that `<2F496E> /Y 1` is not one name. `<2F49> <6E666F>` (the two halves of `/Info`) is the same class and is also not one name; it is not pinned.

6. **The early-return tail bypass is not tested.** No test has a file with a clean catalog and page, an early walk stop (a literal string or a bad stream length) and a missing tail, so the `return (skip, types, true)` at `FlatPDFCheck.swift:172` and `:219` is unpinned (the walk's doc comment at `:145-146` states the behaviour).

7. **The verifier shadowing is not pinned as a test.** `JPEGScanVerifierTests.swift:329-335` pins the `.notClean` result for Se 62 and the `.notBaseline` result for Td 2, and the Se 62 case shows the scrubber refusing first for Se (risk 6), but no test does the same for Ss, Ah or Al, so the shadowing of the verifier's own `.notBaseline` spectral branch is pinned for Se only.

## Follow-ups

1. **Check the startxref offset, or pin the fabricated-tail limit.** `FlatPDFCheck` trusts the startxref number and the xref offsets (`FlatPDFCheck.swift:44-45`). A cheap widening: after the tail token sequence, require that the startxref number points at the `xref` keyword. A test with a cut file plus a fabricated tail would pin whichever behavior is chosen.

2. **Add a progressive-page test to `FlatPDFWriterTests` and a progressive-body test to `FlatPDFCheckTests`.** Use the real ImageIO progressive encode (`JPEGScanVerifierTests.swift:535`) or a hand-built SOF2 file, write it as a page, and assert `FlatPDFCheck.check` is empty. This closes test gap 2 and proves the writer's own output passes for a frame type it accepts.

3. **Pin the remaining image-body metadata shapes.** A JFIF APP0 with a non-zero thumbnail, a late JFIF APP0, and trailing bytes after EOI should each yield `.badImageData` (`FlatPDFCheckTests.swift:211`). Cheap, and it turns the image-body allowlist into pinned behavior.

4. **Pin the hex-name edge cases.** A hex string that decodes to `/J#61vaScript` (gap 4) and a name split across two hex strings (gap 5). Both are small additions to `FlatPDFCheckTests.swift:399`.

5. **Document the early-return tail bypass or close it.** If the tail should always be judged, run the tail check on the bytes the walk did not reach, or at least note in `FlatPDFCheck.swift:169-172` and `:216-220` that the tail is not checked after an early stop. A test would pin it either way.

6. **Simplify the verifier's shadowed `.notBaseline` branch, or note the overlap.** `JPEGScanVerifier.swift:362-363` now checks Ss/Se/Ah/Al that the scrubber already enforced at `MetadataScrubJPEG.swift:455`; only the `td`/`ta` bound remains reachable. A comment, or dropping the dead fields, keeps the next reader from assuming the verifier still guards them independently.

7. **Pin a duplicate `/Type` and an indirect `/Type` in the ownType path.** `FlatPDFCheckTests.swift:259-265` checks the `.disallowedType("?")` for an indirect `/Type` but does not assert whether `.incomplete` is also added; a duplicate `/Type` (risk 5) is untested. Low priority.

## Verdict

sound with follow-ups.

The change is fail-closed on every axis I could test: it adds violations and refuses more input, and no edit removes a violation. The filtered suites on the current tree are green (124 tests, 0 failures). The follow-ups are a startxref check (or a pinned fabricated-tail limit), a progressive-page integration test, and the small image-body and hex-name gaps. No case where the change masks or redacts less than main survived.
