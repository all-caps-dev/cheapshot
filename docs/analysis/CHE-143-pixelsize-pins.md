# CHE-143 pixel-size pins: PDFSource.pixelSize at its edges

Card: CHE-197 on the task board, the test-pin follow-up to CHE-143 (PR #74, `b2348f0`). It pins
`PDFSource.pixelSize` on main at `2b15cbe` at the edges #74 did not test: exactly at the side
cap, just over it, a quarter-turned page whose long side is over the cap, a quarter-turned page
that is accepted with swapped axes, and degenerate boxes (zero width, a negative width PDFKit
keeps as a negative size, NaN on the height only).

Pins live in `Tests/CheapshotCoreTests/PDFPixelSizePinTests.swift`. No source file changed.

## Verdict

The guard holds at every edge tested. All eight pins pass on main, so none is wrapped in
`XCTSkipUnless(ProcessInfo.processInfo.environment["CHEAPSHOT_PIN_GAPS"] != nil)` and none uses
`XCTExpectFailure`. The one shape whose result is not the naive expectation is a negative-width
box: PDFKit keeps it with a negative `size.width`, but `CGRect.width` reads the positive
magnitude, so the guard accepts it at 200 x 200. That is main's behaviour, so it is pinned as
accepted. Only `pixelSize` is pinned, not `render`: a box spanning x = -100..0 is drawn onto a
200 x 200 bitmap, and whether its ink lands on that bitmap is not checked here (this fixture's ink
sits outside the standardised box, so it cannot settle it). If the ink lands off the bitmap, OCR
reads a blank page and that page's text is dropped, which is the case the guard's comment says it
refuses. It cannot let unredacted text through; it can only lose text.

It is still a gap between the guard and its comment, filed here as a follow-up: the comment above
the guard (`PDFSource.swift:111`) says a negative side gives no usable size, but because
`CGRect.width` and `CGRect.height` are always non-negative, the `pw > 0` and `ph > 0` checks only
ever catch an empty or NaN side, never a negative one. Either the comment should drop "negative",
or the guard should refuse a negative `size` side. If the guard is changed, the negative-width pin
must flip to `XCTAssertNil`; its failure then means the pin is out of date, not that the fix is
wrong.

The guard this pins is `Sources/CheapshotCore/PDF/PDFSource.swift:112`: after the quarter-turn
swap at `PDFSource.swift:107-109`, it refuses a size whose `pw` or `ph` is not finite, not
positive, or over `maxCropRenderSide` (`PDFSource.swift:213`, 32,768 px at `renderScale` 2). The
existing #74 coverage is `PDFSourceTests.testPixelSizeRefusesAnAbsurdOrNonFiniteMediaBox`
(`Tests/CheapshotCoreTests/PDFSourceTests.swift:525`) for 1e20, infinity, NaN on the width, 20,000
pt and the 14,400 pt maximum, and `testRotatedPageRendersItsInkAndSwapsTheBitmap`
(`PDFSourceTests.swift:269`) for an in-cap quarter turn. This file adds only the edges those do
not cover.

## Shapes and results

Each test records the box PDFKit actually kept (`page.bounds(for: .mediaBox)`) in its failure
message, and the three over-cap refusals assert the kept side before the nil check, so a box
PDFKit clamped or emptied fails the pin instead of passing it. PDFKit normalises some boxes, so the "kept" column is what the guard actually saw, not
what the fixture asked for. `nil` means `pixelSize` refused the page.

| Shape | Fixture | PDFKit kept | `pixelSize` | Verdict |
|---|---|---|---|---|
| Side exactly at the cap | media box 16,384 x 100 pt | (0, 0, 16,384, 100) | (32,768, 200) | Accepted: `pw == maxCropRenderSide` passes `pw <= cap` |
| Side half a point over the cap | media box 16,384.5 x 100 pt | (0, 0, 16,384.5, 100) | nil | Refused: 32,769 px over the cap |
| Side over the cap | media box 16,400 x 100 pt | (0, 0, 16,400, 100) | nil | Refused: 32,800 px over the cap |
| Quarter turn, height over the cap | media box 100 x 16,385 pt, `/Rotate 90` | (0, 0, 100, 16,385) | nil | Refused: 16,385 pt is 32,770 px on either axis, so this pins the refusal, not the swap (the next row pins the swap) |
| Quarter turn, wide page in cap | media box 14,400 x 100 pt, `/Rotate 90` | (0, 0, 14,400, 100) | (200, 28,800) | Accepted with swapped axes; 14,400 pt is the spec maximum |
| Zero width | media box 0 x 100 pt | (0, 0, 0, 0) | nil | Refused: PDFKit collapses the empty box on read |
| Negative width, as PDFKit keeps it | `setBounds` media box -100 x 100 pt | (0, 0, -100, 100) as a rect, `size.width` -100 | (200, 200) | Accepted: `CGRect.width` reads 100, so `pw > 0` passes (disagrees with the guard's comment; whether `render` keeps the ink is untested; follow-up above) |
| NaN on the height only | `setBounds` media box 100 x NaN pt | (0, 0, 100, NaN) | nil | Refused: `ph.isFinite` fails, width stays finite |

## Notes on the fixtures

- A media box written through `CGContext` with a NaN height collapses on read to an empty box, so
  the NaN-height pin sets the box through `PDFPage.setBounds` after opening the PDF. That keeps
  the width finite at 100 and the height NaN, which is the shape the acceptance asks for.
- A zero-width media box written through `CGContext` is kept by PDFKit as a fully empty box
  (0, 0, 0, 0), not as a box with zero width and height 100. The pin records that and asserts the
  refusal; it does not claim PDFKit keeps a 0 x 100 box.
- The negative-width box is only reachable through `PDFPage.setBounds`; written through
  `CGContext` it is normalised to a positive width before PDFKit reads it. The pin asserts the
  negative `size.width` PDFKit keeps, so a later PDFKit change that starts normalising it will
  fail the pin loudly rather than silently changing what is tested.

## How to run

```
swift build --build-tests && swift test --filter 'PDFPixelSizePinTests'
```

Expected: eight tests, zero failures. The pin suite runs without Vision, so it is safe to run
beside other jobs on the same Mac.
