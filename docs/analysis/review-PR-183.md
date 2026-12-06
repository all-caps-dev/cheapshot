# Review: PR #183 (squash c43cd8f8) JPEGExit: refuse premultiplied canvases with colour above alpha (CHE-362)

Advisory review of merged PR #183, commit `c43cd8f8`. Nothing here changes code.

Line numbers are from the current tree at origin/main (`6f0ac742`). `Sources/CheapshotCore/Redact/JPEGExit.swift`
and `Tests/CheapshotCoreTests/JPEGExitTests.swift` are unchanged between `c43cd8f8` and `6f0ac742`
(`git diff --stat c43cd8f8 HEAD` on both files is empty), so every citation of those two files below is
also a `c43cd8f8` line; `Redact.swift`, `RedactPDF.swift`, `ImageEncoder.swift` and `Output.swift` are
cited from `6f0ac742` only. This review read the commit and the tree; it did not run the test suite.

## Summary

The commit adds an eighth refusal kind to the JPEG exit: `jpeg:premultiplied` (`Sources/CheapshotCore/Redact/JPEGExit.swift:27-29`).
`sealed` now runs `holdsLegalPremultipliedColour` immediately after the layout allowlist and before
the quality check (`JPEGExit.swift:50-53`). That function walks every pixel of a premultiplied
canvas and refuses when any colour byte is above the alpha byte (`JPEGExit.swift:114-149`). It
returns true without reading pixels for the two skip layouts (`JPEGExit.swift:117`), and it fails
closed, returning false, on an unknown byte order (`:124-129`), a decode array or a nil provider
(`:130`), and provider data shorter than the rows need (`:131-133`). Row padding past `width * 4`
is skipped (`:139-145`).

The new tests cover five premultiplied layouts including both 32-bit byte orders
(`Tests/CheapshotCoreTests/JPEGExitTests.swift:381-390`), the refusal at alpha 0, alpha 0x40 with
colour one above, and alpha 0 (`JPEGExitTests.swift:438-460`), a crafted source drawn under
`.copy` and `.normal` onto a cleared canvas with an assertion that each mode really carried the
bad colour (`JPEGExitTests.swift:463-495`), wide-gamut translucent input through `Masker.paint`
and `ImageLoader.upright` (`JPEGExitTests.swift:505-547`), and legal premultiplied colour at every
alpha (`JPEGExitTests.swift:549-578`).

On the three focus questions:

- Can it mask or redact less than before? No. The change only adds a refusal. It never edits,
  clamps or repaints pixels (`JPEGExit.swift:102`), and every canvas the old exit accepted and the
  new one accepts is encoded and returned exactly as before.
- Can it fail open? Not through the scan itself. Every uncertain read (unknown byte order, decode
  array, missing or short provider data) returns false, and the only true return follows a full
  pixel walk. The one theoretical open door is a caller-supplied callback provider that returns
  different bytes on a second read (`JPEGExit.swift:111-113`); no production path does that today,
  because every JPEG canvas the engine seals is `Masker.paint` output from
  `CGContext.makeImage()` (`Sources/CheapshotCore/Redact/Redact.swift:300`,
  `Sources/CheapshotCore/Redact/RedactPDF.swift:335`).
- Does it leave a case the new tests do not pin? Yes, three fail-closed branches and one boundary
  value; those are listed under Test gaps. None is an open hole.

## Correctness risks

### 1. A legal translucent capture could be refused if CoreGraphics rounding ever puts colour one above alpha (speculative)

No such pixel was found; the committed tests measure none. This is a watch item, not a defect.

The scan refuses `colour > alpha` (`JPEGExit.swift:141-143`). A legitimate translucent screenshot
reaches this canvas through `Masker.paint` (`Redact.swift:300`), which draws the decoded image
under `.normal` onto a cleared premultiplied canvas. That draw should keep colour at or below
alpha, and the committed P3 test measures six saturated colours at every alpha through both
`Masker.paint` and `ImageLoader.upright` (`JPEGExitTests.swift:505-547`). But the test covers six
colours, not arbitrary P3 values, and a colour-space match that rounds a premultiplied component
up by one would trip the check.

Failure scenario: a future macOS colour match turns a translucent P3 pixel into sRGB colour
`alpha + 1`. `ImageEncoder.sealJPEG` converts the refusal to `.metadataCheck`
(`Sources/CheapshotCore/Redact/ImageEncoder.swift:127`), `Redact` maps that to
`.metadataCheckFailed` (`Redact.swift:371`) and breaks the encode loop, so the copy is refused and
nothing is written. No pixels are hidden, but the user loses a redacted file for an image that was
fine before this commit. Widening the acceptance corpus (follow-up 3) is the cheap mitigation.

### 2. The refusal surfaces under the metadata wording

`jpeg:premultiplied` is folded into `Failure.metadataCheck` (`ImageEncoder.swift:127`) and reaches
the CLI as `.metadataCheckFailed`, whose sentence is "the encoded copy held metadata outside the
allowed list; nothing was written" (`Sources/CheapshotCLI/Output.swift:136-137`). A pixel refusal
is reported as a metadata refusal. Nothing unsafe follows from it (exit 3, no copy written), but
the message misnames the cause, which matters when a user has to decide whether to retry.

### 3. The scan and the encode read the provider separately

The doc comment warns that the exit scans the provider bytes and then hands the same `CGImage` to
ImageIO, which reads the provider again (`JPEGExit.swift:111-113`). For a callback provider that
returns different bytes on the second read, the scan can pass pixels that the encode does not see.
This is a caller contract, not a check. All engine canvases are `CGContext.makeImage()` output
(`Redact.swift:300`, `RedactPDF.swift:335`), whose bytes are fixed, so the contract holds today.
Failure scenario: a future caller passes a `CGImage` built over a lazily decoded provider whose
data can change between reads; the exit accepts a canvas whose encoded colour is above alpha.

### 4. The default byte-order mapping is pinned by the tests, not by an API guarantee

`holdsLegalPremultipliedColour` treats `byteOrderDefault` as the mapping the tests measure: alpha
at byte 3 for `premultipliedLast` and byte 0 for `premultipliedFirst` (`JPEGExit.swift:124-129`).
The refusal test would fail if that mapping were wrong for any of the five layouts, because it
writes colour and alpha at the layout's `alphaAt` and expects a refusal (`JPEGExitTests.swift:438-460`).
So the mapping is pinned on this OS. A hypothetical big-endian host would read different bytes,
but no current Apple target is big-endian.

### 5. The scan forces the bitmap into memory and walks it on every JPEG

`canvas.dataProvider?.data` materialises the provider (`JPEGExit.swift:130`), and the loop reads
`width * height * 4` bytes per sealed JPEG (`:137-148`). For a 4096 by 4096 canvas that is 64 MB
read per encode, on top of the two encodes the exit already makes. `testPERF_exitCostOnALargeCanvas`
prints time and peak memory but asserts nothing (`JPEGExitTests.swift:722-738`), so a gross cost
regression would not fail CI. Performance only; no correctness effect.

## Test gaps

1. **Decode array.** `JPEGExit.swift:130` returns false when `canvas.decode != nil`, so a legal
   premultiplied canvas with a decode array is refused with `jpeg:premultiplied`. No test builds a
   canvas with a non-nil decode array and asserts that refusal.
2. **Unknown byte order.** `JPEGExit.swift:128` returns false for a byte order other than default,
   32-bit big or 32-bit little endian, and `isApprovedCanvas` (`JPEGExit.swift:86-93`) admits such
   a canvas because it does not check byte order. No test constructs a premultiplied canvas with
   `byteOrder16Little` or `byteOrder16Big` and asserts `jpeg:premultiplied`.
3. **Missing or short provider data.** `JPEGExit.swift:130-133` returns false for a nil provider
   and for provider data shorter than `bytesPerRow * (height - 1) + width * 4`. No test constructs
   either case, so the doc comment's fail-closed claim at `JPEGExit.swift:104-109` is unpinned.
4. **The opaque skip boundary.** `JPEGExit.swift:143` skips the compare only when alpha is 255, so
   alpha 254 with colour 255 must be refused. The refusal table uses (colour, alpha) pairs (0x80, 0), (0x41, 0x40) and
   (1, 0) (`JPEGExitTests.swift:441`), and the crafted-source test adds alpha 1 (`JPEGExitTests.swift:468`), and the acceptance ramp uses colour equal to alpha at every value
   including 254 (`JPEGExitTests.swift:549-578`). The pair alpha 254 and colour 255 is untested.
5. **The skip-layout early return.** `JPEGExit.swift:117` returns true without reading any pixel.
   The existing permitted-layout test builds skip canvases through `CGContext` only
   (`JPEGExitTests.swift:183-208`), so a skip canvas built from a raw provider whose unused fourth
   byte is 0xFF is not pinned as accepted.
6. **Refusal order.** `JPEGExit.swift:51-53` runs the layout check, then the pixel check, then the
   quality check. No test feeds a canvas that fails both the pixel check and the quality range and
   asserts that `jpeg:premultiplied` wins, or that `jpeg:canvas` still wins over both.
7. **The callback-provider contract.** `JPEGExit.swift:111-113` states the contract; no test hands
   the exit a provider that answers differently on a second read and shows the scan and the encode
   disagreeing.
8. **An OS-behaviour pin, not a redaction gap.** `testCraftedSourceDrawnOntoACanvasIsRefused`
   asserts that `.normal` carries crafted colour at alpha 1 (`JPEGExitTests.swift:494`). If a future
   macOS stops carrying it, the test fails even though the scan is still correct.

## Follow-ups

1. Add a refusal test for the decode-array branch (`JPEGExit.swift:130`), a premultiplied canvas
   with a 16-bit byte order (`JPEGExit.swift:128`), and a provider shorter than the rows need
   (`JPEGExit.swift:132-133`), each expecting `jpeg:premultiplied`.
2. Add alpha 254 with colour 255 to the refusal table (`JPEGExitTests.swift:441`), pinning the
   `a != 255` boundary at `JPEGExit.swift:143`.
3. Broaden `testWideGamutTranslucentSourceIsAccepted` (`JPEGExitTests.swift:505`) to random P3
   colours at every alpha, so a one-level rounding false positive from risk 1 fails here rather
   than in a user's run.
4. Give `jpeg:premultiplied` its own refusal reason or message instead of folding it into
   `.metadataCheckFailed` (`ImageEncoder.swift:127`, `Redact.swift:371`, `Output.swift:136-137`).
5. If a non-`makeImage` provider ever reaches the exit, read the provider once and encode from
   those bytes, or add the test from gap 7 to pin the single-read limitation; only encoding from
   the scanned bytes enforces the contract.
6. Keep `testPERF_exitCostOnALargeCanvas` (`JPEGExitTests.swift:722`) in view: the pixel walk is
   O(width * height) per JPEG and PDF page pictures go through the same path
   (`RedactPDF.swift:335`).

## Verdict

sound with follow-ups.

The change only adds a refusal, never edits pixels, and every unreadable or ambiguous case fails
closed, so it cannot mask or redact less than main and cannot fail open through the scan itself.
The new tests pin the five layouts, both draw modes, wide-gamut acceptance and the legal ramp. The
follow-ups are untested fail-closed branches, the alpha-254 boundary, a misleading refusal message
and one documented caller contract; none of them is an open hole today, and no fix is needed before
relying on this commit.
