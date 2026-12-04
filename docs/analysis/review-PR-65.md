# Review: PR #65 (b23bfca, CHE-143): keep CGContext bitmap memory alive across draws

Advisory review only. Nothing in the commit touches `Sources`; it rewrites four test helpers.
Line numbers are from the current tree (`e6b98f94`, two commits behind origin/main `566127e3`; the cited files are unchanged between the two). The four helpers are unchanged since
b23bfca, so their cited lines (`MaskTests.swift:74-84`, `StripMetadataTests.swift:125-138`,
`ImageLoaderTests.swift:52-61`, `LoaderDiffMeasurementTests.swift:149-158`) also match the
commit's own tree. Other `MaskTests.swift` lines moved after b23bfca (`:251`, `:438`, `:465`,
`:646` below were `:217`, `:404`, `:431`, `:518` there). The commit message reports the bug was
found by the overnight review of #55 and checked against the source (card CHE-143).

## Summary

Commit b23bfca (PR #65, merged 2026-11-28) fixes undefined behaviour in four test helpers that
built a bitmap context over a caller-owned Swift array with `CGContext(data: &buf, ...)` and
then painted into it after the initializer returned. The pointer Swift hands over for `&buf` is
only guaranteed for the duration of that call, so the later `ctx.draw` wrote through a pointer
Swift no longer vouched for. Each helper now creates the context, draws, and (in one helper)
reads the pixel inside a single `buf.withUnsafeMutableBytes` closure:
`Tests/CheapshotCLITests/MaskTests.swift:79-84`,
`Tests/CheapshotCLITests/StripMetadataTests.swift:130-137`,
`Tests/CheapshotCoreTests/ImageLoaderTests.swift:55-61`, and
`Tests/CheapshotCoreTests/LoaderDiffMeasurementTests.swift:152-158`.

The change is correct for the four files, but it did not remove the pattern from the repo.
`scripts/mask-sample.swift:18-21` (used by `scripts/check-mask.sh`) had the same
`CGContext(data: &buf, ...)` then `ctx.draw` shape at b23bfca and still has it. And on the
current tree a new test helper brought it back:
`Tests/CheapshotCoreTests/ImageEncoderTests.swift:202-210` (added by PR #160, CHE-66, after
this PR) builds the context with `data: &buf` and draws on the next line. No expected output
changed in b23bfca, no `Sources` file changed, and the four helpers return the same bytes as
before, so the golden tests stay green by construction.

## Correctness risks

1. **The same dangling-pointer pattern survives in two places outside the four files.**
   `Tests/CheapshotCoreTests/ImageEncoderTests.swift:204-208` creates
   `CGContext(data: &buf, ...)` and calls `ctx.draw` after the initializer returns, exactly
   the shape b23bfca removed; the encoder tests compare pixels through this `rgba` helper, so
   the UB sits under real assertions. `scripts/mask-sample.swift:18-21` does the same in the
   numeric pixel check that `scripts/check-mask.sh` runs; it is not in the test suite, so no
   test result depends on it, but its numbers rest on the same undefined behaviour.
2. No pointer escapes its closure in the four touched files. In each helper the context is
   declared inside the closure and released at closure exit, before the array's exclusive
   access ends: `MaskTests.swift:79-84`, `StripMetadataTests.swift:130-137`,
   `ImageLoaderTests.swift:55-61`, `LoaderDiffMeasurementTests.swift:152-158`. The array
   itself outlives the closure (`MaskTests.swift:77`, `StripMetadataTests.swift:128`,
   `ImageLoaderTests.swift:53`, `LoaderDiffMeasurementTests.swift:150`), so CoreGraphics can
   write through the pointer for the whole time the context exists. CoreGraphics does not take
   ownership of the buffer, and the last draw happens before the context dies.
3. Every other context in these four files allocates its own memory with `data: nil`, so there
   is no caller buffer to dangle: `MaskTests.swift:44`, `:438`, `:465`, `:646`;
   `StripMetadataTests.swift:41`, `:244`; `ImageLoaderTests.swift:31`;
   `LoaderDiffMeasurementTests.swift:58`, `:118`.
4. Buffer size and row stride agree. Each helper allocates `width * height * 4` bytes and
   passes `bytesPerRow: width * 4` with `premultipliedLast`, so there is no padding mismatch:
   `MaskTests.swift:77-81`, `StripMetadataTests.swift:128-132`, `ImageLoaderTests.swift:53-57`,
   `LoaderDiffMeasurementTests.swift:150-155`. A mismatch would be a wrong-pixels bug, not a
   lifetime bug, and none is present.
5. `StripMetadataTests.swift:136` now reads the pixel through `raw` inside the same closure,
   which is the correct pattern; reading `buf` directly there instead would be an overlapping
   access to `buf`, which the compiler rejects for a local array captured by a non-escaping
   closure. The bounds assumption is unchanged from main: `o + 4` must be inside the buffer
   (`:135`). The two call sites pass (70,10) and (10,10) against an 80x120 output
   (`StripMetadataTests.swift:163`, `:199`), so both are in bounds today.
6. A zero-width or zero-height image gives an empty buffer and a possibly nil `baseAddress`
   (`MaskTests.swift:77`, `ImageLoaderTests.swift:53`). Then `CGContext(data: nil, width: 0,
   height: 0, ...)` may return nil, and `XCTUnwrap` fails with its generic message rather than
   a clear one. No UB, and this is unchanged from main.
7. The remaining force unwrap `CGColorSpace(name: CGColorSpace.sRGB)!`
   (`MaskTests.swift:81`, `StripMetadataTests.swift:132`) is pre-existing and cannot fail on a
   supported macOS build; not a lifetime risk.
8. `MaskTests.swift:251` passes `&st` to `stat`, which is a synchronous C out-parameter, not a
   stored pointer; unaffected by this change.

## Test gaps

1. No test exercises the four helpers directly. The fix is invisible when it works, and a
   revert can still pass because the old dangling pointer usually stayed valid. A direct test
   that reads a known pixel of a synthetic PNG through `pixels()` would fail deterministically
   only with allocator churn or a sanitizer, so it is worth adding anyway:
   `MaskTests.swift:74`.
2. `StripMetadataTests.pixel(_:x:y:)` has no bounds guard (`StripMetadataTests.swift:125-138`).
   No test passes x or y at the image edge, or a 1x1 image, so an out-of-range call would trap
   inside the closure with no test covering that path.
3. No test covers a zero-size or 1x1 image through any of the four helpers, so the nil-context
   path above is untested: `ImageLoaderTests.swift:52`, `LoaderDiffMeasurementTests.swift:149`,
   `MaskTests.swift:74`.
4. The helpers are duplicated copies of the same routine, so the pattern can drift back in one
   file without the others noticing: `MaskTests.swift:74`, `StripMetadataTests.swift:125`,
   `ImageLoaderTests.swift:52`, `LoaderDiffMeasurementTests.swift:149`. This has already
   happened once: `ImageEncoderTests.swift:202` is a fifth copy, written after this PR with the
   old unsafe shape.
5. Nothing enforces the rule. Other test files use the caller-buffer pattern correctly, with
   the context inside the closure: `Tests/CheapshotCoreTests/JPEGExitTests.swift:30-35`,
   `:45-48`, `:361-364`; `Tests/CheapshotPortableTests/FlatPDFWriterTests.swift:329-338`;
   `Tests/CheapshotCoreTests/PDFSourceTests.swift:249-254`, `:329-334`;
   `Tests/CheapshotCoreTests/PDFLayerBoxesTests.swift:263-268`;
   `Tests/CheapshotPortableTests/JPEGScanVerifierTests.swift:438-441`;
   `Tests/CheapshotPortableTests/MetadataScrubJPEGTests.swift:901-904`. No lint or test fails on
   `data: &`, which is how `ImageEncoderTests.swift:204` got in.

## Follow-ups

1. Move `ImageEncoderTests.rgba` (`ImageEncoderTests.swift:202-210`) and
   `scripts/mask-sample.swift:17-22` to the `withUnsafeMutableBytes` shape b23bfca used.
2. Add one shared RGBA helper in a test support file and use it from the five test helpers
   above (the four from this PR plus `ImageEncoderTests.rgba`), so the safe pattern exists once.
3. Add a cheap guard against `CGContext(data: &` (a grep in CI or a check script), since the
   pattern has already come back once.
4. Guard or precondition `x` and `y` in `StripMetadataTests.pixel` (`StripMetadataTests.swift:125`),
   and add a 1x1 and a zero-size image case to at least one helper test.
5. Add a direct helper test with a known pixel value (`MaskTests.swift:74`), so a revert has
   some chance of failing without a sanitizer.
6. Note in `Sources` that `ctx.makeImage()` copies the bitmap data, which is why a `CGImage`
   may outlive its context: `Sources/CheapshotCore/Mask/Masker.swift:635`,
   `Sources/CheapshotCore/OCR/ImageLoader.swift:110`,
   `Sources/CheapshotCore/PDF/PDFSource.swift:253`, `:269`,
   `Sources/CheapshotCore/Redact/ImageEncoder.swift:278`. Every `Sources` context but one uses
   `data: nil`; the one caller-buffer context, `ImageEncoder.swift:109-115` (added by PR #160),
   creates, draws and returns inside one `withUnsafeMutableBytes` closure, so it is safe. This
   test fix cannot hide a `Sources` lifetime bug, because the tests' buffer never reaches
   `Sources`.
7. Consider an ASan or TSan job for the test targets in CI; it would catch this class of UB
   automatically. No code change is needed for it.

## Verdict

sound with follow-ups

The four helpers are fixed correctly and no pointer escapes in them, and the change cannot hide
a `Sources` lifetime bug. The follow-ups matter more than usual for a test-only change: the
same unsafe shape is still in `scripts/mask-sample.swift:18` and has come back in
`ImageEncoderTests.swift:204`, so the fix is not yet repo-wide.
