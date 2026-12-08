# Notes: ImageLoader decode, size limits and orientation

Advisory write-up of `Sources/CheapshotCore/OCR/ImageLoader.swift` at `e5a2ec19`. It covers how a
file or a byte buffer becomes the upright `CGImage` that OCR reads, where size is limited and
where it is not, and which tests pin each claim. No source or test file changed.

## Purpose

`ImageLoader` turns an image file, or the bytes of one, into the upright first frame that Vision
reads. It exists so `CheapshotCore` builds on iOS: the old loader used AppKit's `NSImage`, which
does not exist there (`ImageLoader.swift:3-5`). The ImageIO path is pinned to `NSImage`'s output
on every EXIF orientation, so the switch cannot change what Vision reads
(`ImageLoader.swift:4-5`, `Tests/CheapshotCoreTests/ImageLoaderTests.swift:179-194`).

Its callers:

- The text read: `Pipeline.readImage(path:)` and `Pipeline.readImage(data:)`
  (`Sources/CheapshotCore/Pipeline/Pipeline.swift:355-364`), reached from the CLI file read through `Pipeline.read`
  (`Sources/CheapshotCLI/Runner.swift:665`, `Pipeline.swift:741-760`) and from the clipboard read
  (`Runner.swift:868`, `889`).
- `cheapshot mask` and `cheapshot allow`: `ImageLoader.decodeFile` in
  `Sources/CheapshotCLI/Runner.swift:533` (mask) and `Sources/CheapshotCore/Mask/Masker.swift:62`
  (allow, through `Masker.strippedPNG` at `Runner.swift:374`). The clipboard mask sources use
  `load(path:)` and `load(data:)` instead, at `Runner.swift:878` and `Runner.swift:897`.
- The redaction engine's own input load: `ImageLoader.decode` at
  `Sources/CheapshotCore/Redact/Redact.swift:519`.
- The Vision warm-up: `ImageLoader.load(data:)` at `Sources/CheapshotCore/OCR/WarmUp.swift:35`.

## Flow

File path (`load(path:)`):

1. `source(path:)` opens a `CGImageSource` with `CGImageSourceCreateWithURL`
   (`ImageLoader.swift:49-51`).
2. `decode(src)` returns the upright first frame (`ImageLoader.swift:67-72`). It refuses a source
   with no frames, decodes frame 0, reads the EXIF orientation (`ImageLoader.swift:54-58`), and
   returns the raw decode untouched when the orientation is 1 (`ImageLoader.swift:70`).
3. Any other orientation goes through `upright(_:orientation:)` (`ImageLoader.swift:89-111`),
   which draws into a new 8-bit sRGB premultiplied canvas (`ImageLoader.swift:105-110`) with the
   transform for that EXIF case (`ImageLoader.swift:95-104`).
4. If ImageIO returns nil, macOS falls back to `NSImage` (`ImageLoader.swift:117-130`), pinned to
   one pixel per point with an identity transform (`ImageLoader.swift:121-122`). Off macOS the
   fallback returns nil (`ImageLoader.swift:127-129`). The fallback is the only path that accepts
   SVG (`ImageLoader.swift:115-116`).

Bytes (`load(data:)`): one `CGImageSourceCreateWithData` and the same `decode`, with no AppKit
fallback (`ImageLoader.swift:21-23`).

Sizes: `pixelSize(path:)` and `pixelSize(data:)` return the width and height after the
orientation is applied (`ImageLoader.swift:27-30`, `43-45`). `orientedSize` reads the header's
pixel dimensions and swaps them for orientations 5 to 8 (`ImageLoader.swift:75-81`). The read
path bills tokens from that size (`Pipeline.swift:391-394`, `Sources/CheapshotPortable/Tokens.swift:5-11`).

`decodeFile(path:)` returns the upright first frame plus the frame count, through ImageIO only
and with no fallback, so `mask` and `allow` refuse an SVG (`ImageLoader.swift:32-40`).

## Edge cases

- Unreadable input: a junk file, a missing file and empty `Data` all return nil
  (`ImageLoader.swift:68`, `ImageLoaderTests.swift:167-174`).
- Out-of-range EXIF orientation: values outside 1 to 8 are clamped to 1, so the file is treated
  as upright (`ImageLoader.swift:54-58`). The test patches a JPEG tag to 0 and 9
  (`ImageLoaderTests.swift:129-150`).
- Multi-frame files: only the first frame is decoded, and `decodeFile` reports how many frames
  the file held (`ImageLoader.swift:37-40`, `68`, `ImageLoaderTests.swift:152-159`).
- SVG: accepted by `load(path:)` on macOS through the AppKit fallback, refused by `decodeFile`
  (`ImageLoaderTests.swift:196-207`). Its `pixelSize(path:)` reports 0x0 because NSImage reports
  an SVG's pixel size as 0x0 (`ImageLoaderTests.swift:203-204`).
- Lazy decode: `decode` passes no `kCGImageSourceShouldCacheImmediately`
  (`ImageLoader.swift:68`), so a corrupt rotated file can return a lazily decoded image that
  draws as a blank canvas instead of failing (noted in `docs/analysis/review-PR-159.md:61`).
- Truncated pixel data: a PNG, JPEG or BMP cut off mid-stream still decodes with ImageIO filling
  the missing part, and there is no truncation detector (`Redact.swift:515-518`).
- Orientation 1 is ImageIO's own decode, byte for byte (`ImageLoader.swift:70`,
  `ImageLoaderTests.swift:85-93`). Rotated and mirrored files go through a new 8-bit sRGB canvas,
  so a 16-bit Display P3 source is converted (`ImageLoader.swift:105-110`; measured in
  `docs/analysis/review-PR-159.md:14`).
- Size limits: `ImageLoader` itself has no byte or pixel limit on any entry point
  (`ImageLoader.swift:15-45`). Limits live in the redaction engine: 256 MB input bytes and 120
  megapixels (`Redact.swift:155-156`), checked on the file descriptor before reading
  (`Redact.swift:610-633`) and on the header pixel count before decoding
  (`Redact.swift:507-513`), then again on the decoded image (`Redact.swift:520-521`). The text
  read path has no image size limit; its only size cap is the 50 MB text-file limit
  (`Pipeline.swift:767`, `789`).
- Tall images: OCR refuses a banded plan over 40 bands, which is 512 + 39 * 320 px of height
  (`Sources/CheapshotCore/OCR/OCR.swift:102-105`, `Sources/CheapshotPortable/OCR/Bands.swift:18-27`).
  This refusal happens before any Vision request (`OCR.swift:101`).

## Test coverage

| Claim | Test |
|---|---|
| Every EXIF orientation 1 to 8 decodes upright in PNG, JPEG and HEIC, with oriented sizes | `ImageLoaderTests.swift:69-83` |
| Orientation 1 is the file decoded as is, same bytes and alpha | `ImageLoaderTests.swift:85-93` |
| `load(data:)` matches `load(path:)` on orientation 6 | `ImageLoaderTests.swift:95-104` |
| `decodeFile` and `load(path:)` give the same pixels on every orientation (CHE-65) | `ImageLoaderTests.swift:110-124` |
| Out-of-range orientation 0 and 9 are upright on both paths | `ImageLoaderTests.swift:129-150` |
| `decodeFile` counts frames and refuses junk or a missing file | `ImageLoaderTests.swift:152-165` |
| Junk, missing file and empty data are nil | `ImageLoaderTests.swift:167-174` |
| ImageIO output matches NSImage pixel for pixel on every orientation (macOS) | `ImageLoaderTests.swift:179-194` |
| SVG loads through the AppKit fallback and is refused by `decodeFile` (macOS) | `ImageLoaderTests.swift:196-207` |
| Mask boxes land on upright text on all 8 orientations | `Tests/CheapshotCLITests/MaskTests.swift:149-177` |
| Decode, paint and encode produce an upright PNG with no orientation tag left, all 8 orientations | `Tests/CheapshotCoreTests/RedactOrientationTests.swift:106-139` |
| A rotated JPEG reads and redacts upright | `Tests/CheapshotCoreTests/RedactImageTests.swift:270-294` |
| A rotated photo fixture is stored rotated and reads upright | `Tests/CheapshotCLITests/PipelineParityTests.swift:77-83` |
| Metadata canary images decode through `load(data:)` and `load(path:)` | `Tests/CheapshotCoreTests/MetadataCanaryTests.swift:180`, `317` |
| Redaction refuses over the byte limit and over the pixel limit | `Tests/CheapshotCoreTests/RedactEngineTests.swift:831-832`, `1061-1079` |
| The 120 megapixel constant is pinned | `RedactEngineTests.swift:853` |
| `upright` is exercised on orientation 6 before paint | `Tests/CheapshotCoreTests/JPEGExitTests.swift:532` |
| Loader parity measurement against the old thumbnail-with-transform decode | `Tests/CheapshotCoreTests/LoaderDiffMeasurementTests.swift:1-15` |

Known gaps in that coverage:

- The out-of-range clamp is tested only with JPEG (`ImageLoaderTests.swift:129-150`), and ImageIO
  normalizes that patched tag; no PNG, HEIC or TIFF with a bad tag has a test
  (`docs/analysis/review-PR-159.md:41`).
- The mask orientation test builds its fixtures with `ImageLoader.upright` itself
  (`MaskTests.swift:158-159`), so a symmetric mapping bug cancels out; the independent pin is the
  macOS-only NSImage parity test (`ImageLoaderTests.swift:179-194`)
  (`docs/analysis/review-PR-159.md:43`).
- No parity case runs the old and new loader on the same SVG (`docs/analysis/review-PR-22.md:35`).

## Follow-ups

1. Decide whether the text read path should have a pixel limit. `ImageLoader` has none, so a
   header claiming a huge picture is decoded (and, when rotated, drawn into a full-size canvas)
   with no pixel check; the band limit only bounds height (`ImageLoader.swift:67-72`, `105-107`,
   `OCR.swift:100-105`). The redaction path already refuses at
   `Redact.swift:507-521`.
2. Decide whether `decode` should pass `kCGImageSourceShouldCacheImmediately`
   (`ImageLoader.swift:68`). It would force a corrupt rotated file to fail in `decodeFile`
   instead of drawing a blank canvas, but it changes the read path too, so measure first
   (`docs/analysis/review-PR-159.md:61`).
3. Add a bad-orientation-tag test in PNG, HEIC and TIFF, since the clamp at
   `ImageLoader.swift:54-58` is pinned only through JPEG (`docs/analysis/review-PR-159.md:41`).
4. Add a non-macOS-independent orientation pin for the mask path, because `MaskTests` builds its
   fixtures with the same `upright` it is testing (`docs/analysis/review-PR-159.md:43`).
5. Add a loader parity case for SVG, or state in `PipelineParityTests` that SVG is deliberately
   out of parity scope (`docs/analysis/review-PR-22.md:35`).
6. Consider whether `decodeFile` should reject a source whose decoded pixel count overflows or
   exceeds a limit. Today it returns whatever ImageIO produced (`ImageLoader.swift:37-40`), and
   only the redaction path re-checks the decoded size (`Redact.swift:520-521`).
