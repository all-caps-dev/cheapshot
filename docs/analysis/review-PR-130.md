# Advisory review: PR #130, PDF word pairs, layer misses and pixelRect pins (CHE-171..173)

Reviewed commit: `18e9ac9bab5664d2e2f087b5ab3b1cfdca23d61c`, "tests: pin PDF word pairs, layer misses and pixelRect (CHE-171..173) (#130)", 2026-12-03, squashed onto `5e983d2410766375d2e50010da4ef69a3629765a`. Current tree: `e6b98f94dd367aa723bebd992955df45c16ff342`.

Scope: advisory only. This is not a pre-push-review and it ships nothing. The commit adds three test files and changes no source. `git diff 18e9ac9 HEAD` is empty for the three test files, so their line numbers hold at both commits. `Sources/CheapshotCore/PDF/PDFSource.swift` gained a doc-comment rewrite after the commit (`git diff 18e9ac9 HEAD` shows only that comment), so its line numbers below are from the current tree and its code is unchanged. `Sources/CheapshotCore/PDF/PDFLayerBoxes.swift` and the two existing PDF test files are unchanged.

Evidence: the builder ran `swift build`, then `swift test --filter 'PDFWordPairTests|PDFLayerMissTests|PixelRectTests'`: 19 tests, 0 failures, 0.006 s. None of them touches Vision or a PDF fixture. The `words` behaviour in risks 3 and 5 was measured by running a copy of `PDFSource.words` (`PDFSource.swift:156-163`) on the inputs quoted; everything else here is a static read of the code.

## Summary

PR #130 adds `Tests/CheapshotCoreTests/PDFWordPairTests.swift` (41 lines, 6 tests), `Tests/CheapshotCoreTests/PDFLayerMissTests.swift` (57 lines, 4 tests, one macOS-only) and `Tests/CheapshotCoreTests/PixelRectTests.swift` (91 lines, 9 tests). It is pure addition: 189 insertions and 0 deletions, so no existing expected output moved.

The tests pin `PDFSource.words` and `PDFSource.wordPairs` (`PDFSource.swift:156-167`), the `layerMisses` floor and strict share test plus its layer-line flattening (`PDFSource.swift:142-150`), `PDFLayerBoxes.pixelRect` on rotations 0, 45, 90, 180 and 270 with scale 1 and 2 and an offset crop box (`PDFLayerBoxes.swift:131-148`), `PDFLayerBoxes.withoutWhitespace` (`PDFLayerBoxes.swift:123-125`), and `PDFSource.isFixedPitch` on macOS (`PDFSource.swift:204-212`).

Answer to the review's focus. Word pairing and layer misses are mostly pinned: the floor fails on either side of 3 (`PDFLayerMissTests.swift:14-17`), the share comparison fails if it becomes `>=` (`PDFLayerMissTests.swift:25-27`), and both directions of the layer-line flattening fail if pairing goes per line (`PDFLayerMissTests.swift:38-43`). Two looser spots remain: the share constant is pinned only to the range 0.5 up to (not including) 0.75 (risk 2), and no test has two OCR lines whose cross-line pairing would change the count (risk 4). `pixelRect` rounding is not pinned at all: every input and expected value is an integer at scale 2 or 1 (`PixelRectTests.swift:24-71`), so a change to round, truncate or `.integral` the output passes every mapping test (risk 1). That is the one gap that matters for the stated focus.

`PDFLayerBoxes` has no production caller today: a whole-tree grep finds only its declaration (`PDFLayerBoxes.swift:14`), and `PDFSource.renderCropBox` is called only from tests (`PDFSource.swift:230`). The tests are the only exercise of `pixelRect` and `withoutWhitespace`, so what they pin is all the guard there is until the painter is wired in.

## Correctness risks

1. **`pixelRect` rounding is unpinned.** Every case feeds integer rects, integer crop boxes and scale 1 or 2 (`PixelRectTests.swift:24-71`), and every expected rect is integral (`PixelRectTests.swift:28, 36, 44, 52, 61, 70`). The implementation does no rounding (`PDFLayerBoxes.swift:143-147`), while the raster it must match is sized with `.rounded()` (`PDFSource.swift:240`). A change that rounds, truncates or calls `.integral` on the mapped rect therefore passes all nine tests. The tolerance is 0.001 on each component (`PixelRectTests.swift:16-19`), which cannot see a half-pixel shift. The end-to-end tests do not cover this either, because their oracle `expectedPixels` is a copy of the same formula (`Tests/CheapshotCoreTests/PDFLayerBoxesTests.swift:92-110`) and they only check containment with insets (`PDFLayerBoxesTests.swift:129-134`). Severity: the pin does not do what its title claims for rounding.

2. **The share constant is pinned only to a range.** The tests prove that a share of 0.5 is not a miss and 0.75 is (`PDFLayerMissTests.swift:25-30`), so they pin the strict `>` and any constant from 0.5 up to, but not including, 0.75. A change of `missingLineShare` (`PDFSource.swift:54`) to 0.6 or 0.7, which loosens the lane's fallback and lets a dropped line scoring 0.7 through, passes both assertions. A 2-of-3 case (0.667, expected a miss) would fail for any constant at or above 0.667 and narrow the range to 0.5 up to 0.667.

3. **The "x y" case is described wrongly and does not test what it says.** The comment says the third line "carries one" pair (`PDFLayerMissTests.swift:18`), but `words` drops every token with fewer than two letters (`PDFSource.swift:159-161`), so `words("x y")` is empty (measured) and `wordPairs` returns no pairs. The assertion still passes because zero is under the floor, but the intended one-pair boundary is never exercised. A two-word line such as "alpha beta" would be the real case.

4. **The OCR cross-line invariant is unpinned.** The doc comment says each OCR line makes its own pairs and no OCR pair spans two lines (`PDFSource.swift:136-137`), which is what the per-line loop does (`PDFSource.swift:144-145`). No test has two OCR lines that are individually under the floor while a pair spanning their break would change the count, so a mutation that lets a line borrow the next line's first word would pass. The nearest test, the three-line empty-layer case (`PDFLayerMissTests.swift:19`), only catches a wholesale flattening of all OCR lines into one stream.

5. **The accent claim is unpinned and inaccurate.** The `words` doc says an accent drops away (`PDFSource.swift:153`), and the test file says nothing asserts accents (`PDFWordPairTests.swift:10`). `decomposedStringWithCompatibilityMapping` splits a precomposed accent into a base letter plus a combining mark, and Swift keeps that as one `Character` whose `isLetter` is true, so `filter(\.isLetter)` (`PDFSource.swift:160`) keeps the accent attached instead of dropping it. Measured: `words("caf\u{E9}")` and `words("cafe\u{301}")` both give `cafe` plus U+0301, not `cafe`. A precomposed and a decomposed accent still meet, so a layer and an OCR read that both carry the accent agree; but a read that drops the accent on one side does not match the other, which the comment says it would. No test settles it.

6. **The iOS branch of `isFixedPitch` has no test.** The only test of it is compiled out off macOS (`PDFLayerMissTests.swift:46-56`), so the UIKit branch (`PDFSource.swift:207-208`) and the plain `false` branch (`PDFSource.swift:209-210`) are never asserted. The iOS Core run exists (`scripts/check-ios-core.sh:65-74`), so the branch runs there, but nothing pins it: a change that always returned `false` would pass every test on iOS.

7. **The end-to-end oracle is a copy of the implementation.** `expectedPixels` (`PDFLayerBoxesTests.swift:92-110`) repeats the mapping arithmetic from `PDFLayerBoxes.swift:131-148` line for line, so those tests cannot detect a change made in both places or a systematic rounding choice; only `PixelRectTests` has independent literals. That is fine as far as it goes, but it means the literal pins carry all the weight, and they are integral (risk 1).

## Test gaps

1. **No fractional scale or fractional geometry in `pixelRect`.** The only scales are 2 and 1 (`PixelRectTests.swift:28, 36, 44, 52, 61, 70`). The real caller computes `dpi / 72` for any positive dpi (`PDFLayerBoxes.swift:42`), so dpi 96 gives 1.3333 and dpi 120 gives 1.6667; neither is tested, and no crop origin or rect coordinate is fractional. A case at scale 4/3 with a fractional crop origin would pin both the multiply and the absence of rounding.

2. **No rect outside the crop box.** The type doc says a line outside the crop gives a box outside the raster, which the painter clips (`PDFLayerBoxes.swift:12-13`), but every test rect sits inside its crop box (`PixelRectTests.swift:24-71`). A mutation that clamped the mapped rect to the crop box would pass all nine tests and change what `Masker.paint` clips.

3. **No degenerate rect.** `pixelRect` has no guard on the rect; `boxes` filters unusable bounds before calling it (`PDFLayerBoxes.swift:53-54`). A zero-width or zero-height rect, or a negative-size rect, is untested, so a change that swapped width and height or produced a negative extent there would not show.

4. **No one-pair OCR line.** The floor is tested at two pairs and three pairs (`PDFLayerMissTests.swift:14-17`), but not at exactly one pair (two words of at least two letters each). That is the boundary the "x y" line was meant to cover (risk 3).

5. **No 2-of-3 share case.** As in risk 2, a line with two of three pairs missing (0.667) is absent, so the upper side of `missingLineShare` is unpinned (`PDFLayerMissTests.swift:24-31`).

6. **No accent case.** Neither `words` nor `layerMisses` sees a precomposed or decomposed accent (`PDFWordPairTests.swift:13-23`, `PDFLayerMissTests.swift:13-44`). The existing end-to-end test only pins the ligature (`Tests/CheapshotCoreTests/PDFSourceTests.swift:135`), not an accent.

7. **No OCR cross-line case.** As in risk 4, a fixture such as `ocrLines: ["alpha beta", "gamma delta"]` with a layer holding only "beta gamma" would tell per-line pairing from cross-line pairing.

8. **The iOS test floor was not raised.** The script says to raise `min_tests` when tests are added (`scripts/check-ios-core.sh:29-30`), and the PR adds 18 tests that compile for iOS: 6 in `PDFWordPairTests`, 3 in `PDFLayerMissTests` (the macOS method is excluded) and 9 in `PixelRectTests`. The floor stays at 187 (`scripts/check-ios-core.sh:30`), so a whole new suite could still go missing unnoticed under the old floor.

9. **`withoutWhitespace` has no Unicode-space sweep.** The one case covers space, tab, newline, carriage return and no-break space (`PixelRectTests.swift:77-80`), which is enough to catch a narrowing to ASCII whitespace. Other members of `CharacterSet.whitespacesAndNewlines`, such as U+2028, U+3000 and U+2003, are not exercised, so a narrowing to a smaller non-ASCII set that still contains U+00A0 would pass.

## Follow-ups

1. **Pin `pixelRect` rounding with fractional inputs.** Add a case at scale 4/3 (dpi 96) with a fractional crop origin and a fractional rect edge, and assert the exact mapped values with a tolerance far below 0.001, or assert `.rounded()` and `.integral` variants separately so a rounding choice cannot pass silently. This is the main follow-up for the stated focus (risk 1, gaps 1 and 3).

2. **Add the two boundary cases the tests claim to cover.** A one-pair line (two two-letter words) under the floor and a 2-of-3 share line above it; fix the "x y" comment at `PDFLayerMissTests.swift:18` or replace the line with "alpha beta" (risk 3, gaps 4 and 5).

3. **Settle the accent behaviour.** Add a precomposed and a decomposed accent to `words` and to a `layerMisses` pair, and either correct the "an accent drops away" wording at `PDFSource.swift:153` (the accent stays, measured) or strip combining marks in `words` if dropping was the intent (risk 5, gap 6).

4. **Pin the OCR pairing side.** Add the two-line OCR fixture above so the "no OCR pair spans two lines" comment at `PDFSource.swift:136-137` has a test behind it (risk 4, gap 7).

5. **Cover the iOS branch of `isFixedPitch`.** Add a UIKit test under `#if canImport(UIKit)` using a monospaced `UIFont` and a proportional one, so the branch at `PDFSource.swift:207-208` is pinned on the Simulator run (risk 6).

6. **Raise the iOS test floor** in `scripts/check-ios-core.sh:30` by the 18 tests this PR adds, to at least 205, as the comment at line 29 asks (gap 8).

7. **Keep the literal pins independent.** Either note in `PDFLayerBoxesTests.swift:89-91` that `expectedPixels` mirrors the implementation by design, or replace it with the same literal expectations `PixelRectTests` uses, so a systematic mapping error cannot be copied into both sides (risk 7).

## Verdict

sound with follow-ups.

The three files add only tests, every pin is correct on main, and the builder's filtered run passed 19 of 19. Word-pair and layer-miss regressions are caught at the floor, the share strictness and the layer flattening; the loose spots are the share constant's range and the OCR cross-line detail. `pixelRect` rounding is the one pin that does not do its job, because all of its inputs and expected outputs are integers; that is a coverage gap, not a wrong test, and it does not affect production today because `PDFLayerBoxes` has no caller yet.
