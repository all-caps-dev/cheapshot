# ImageMetadata: what the redact exit keeps and drops

Read-only analysis of `Sources/CheapshotCore/Redact/ImageMetadata.swift` (822 lines), written for
CHE-755 at origin/main `df614ee7`; line cites are anchored at this branch's base `2fa5326`, where no cited file differs. No source file changed. Every claim cites a file and line in
this tree. The shape follows [notes-ledger-format.md](notes-ledger-format.md).

The file holds four things, all `static`, on one `enum ImageMetadata`
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:21`):

| Part | Lines | Role at the exit |
|---|---|---|
| Allowlists and the sRGB name | `Sources/CheapshotCore/Redact/ImageMetadata.swift:27-64` | The key vocabulary both readers judge against |
| `violations(in:format:width:height:)` and its parts | `Sources/CheapshotCore/Redact/ImageMetadata.swift:71-146`, `236-318` | Post-encode check of the output bytes, called at `Sources/CheapshotCore/Redact/ImageEncoder.swift:215` |
| `kinds(in:)` and `propertyKinds(_:)` | `Sources/CheapshotCore/Redact/ImageMetadata.swift:154-198` | Source-side reader behind `metadata_found`, called at `Sources/CheapshotCore/Redact/Redact.swift:527` |
| `rebuildPNG`, `pngStreamViolations`, `jpegHeader`, `jpegFrameSize` | `Sources/CheapshotCore/Redact/ImageMetadata.swift:375-493`, `642-778`, `792-822` | Byte-level checks of the two formats with their own stream structure, called at `Sources/CheapshotCore/Redact/ImageEncoder.swift:183`, `188`, `195` |

Both metadata readers return kind names only ("gps", "thumbnail"), never a value from the file
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:6`), and both go through ImageIO's parsed view
(`CGImageSourceCopyPropertiesAtIndex`, `CGImageSourceCopyProperties`,
`CGImageSourceCopyMetadataAtIndex`: `Sources/CheapshotCore/Redact/ImageMetadata.swift:85`, `91`, `256`).

## Summary

The output check (`violations`) walks six things in order: container type and frame count
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:76-79`), auxiliary images by name
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:82`), per-image properties
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:88`), container properties
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:91`), XMP tags
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:95-97`), and the decoded size plus any embedded
thumbnail (`Sources/CheapshotCore/Redact/ImageMetadata.swift:100-108`). Anything outside the
allowlists is a kind name; an empty, sorted array means clean
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:109`), and a non-empty one is what
`scrubAndCheck` throws as `.metadataCheck` (`Sources/CheapshotCore/Redact/ImageEncoder.swift:216-217`).
The one allowlist-clean test walks every writable format and pins both readers at once
(`Tests/CheapshotCoreTests/ImageEncoderTests.swift:437-447`).

The source reader (`kinds`) reports ten names: `exif`, `gps`, `tiff`, `iptc`, `xmp`, `maker`,
`text`, `thumbnail`, `icc`, `frames`
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:150-153`). The canary test's known set at
`Tests/CheapshotCoreTests/ImageEncoderTests.swift:732` lists nine of them (no `text`, which a
JPEG canary cannot produce); `text` is pinned on its own at `:747-757` and `:761-768`. It never reports a dictionary that
holds only the bitmap's own description
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:60-64`, `186`, `190`), so a fresh encode shows
`metadata_found` as empty (`Tests/CheapshotCoreTests/ImageEncoderTests.swift:446`).

TLDR: the exit keeps nine scalar keys, five small dictionaries, four container keys, TIFF-mirroring
XMP tags, and for PNG only the canvas plus the decoded pixels; it drops every other key, every
auxiliary image, every non-mirroring XMP tag, every value-bearing chunk of the original PNG, and
every JPEG APP2 (refused before the frame header, stripped after it).

## What is kept

### Top-level per-image keys

`allowedTopLevel` (`Sources/CheapshotCore/Redact/ImageMetadata.swift:27-31`) is the whole scalar
vocabulary. Five of the nine are also judged by value
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:119-127`):

| Key | Kept as | Kind if wrong | Test |
|---|---|---|---|
| `ColorModel`, `Depth`, `HasAlpha` | present, value unchecked | none | `Tests/CheapshotCoreTests/ImageEncoderTests.swift:437-442` |
| `PixelWidth`, `PixelHeight` | must equal the canvas (`Sources/CheapshotCore/Redact/ImageMetadata.swift:123-124`, and the decoded image at `:101`) | `size` | `Tests/CheapshotCoreTests/ImageEncoderTests.swift:609-623` |
| `ProfileName` | must be `sRGB IEC61966-2.1` (`:54`) | `icc` | no test of the `icc` branch; `Tests/CheapshotCoreTests/ImageEncoderTests.swift:660-677` pins only that a wide-gamut canvas comes out naming sRGB |
| `Orientation` | must be 1 (`:121`) | `orientation` | no test of the `orientation` branch; `Tests/CheapshotCoreTests/ImageEncoderTests.swift:437-442` and the stub at `:1181` show only that 1 passes |
| `PrimaryImage` | present, value unchecked (HEIC) | none | `Tests/CheapshotCoreTests/ImageEncoderTests.swift:1181` uses it in a stub |
| `Headroom` | a CFNumber equal to exactly 1 (`:125`, `143-146`) | `hdr` | `Tests/CheapshotCoreTests/ImageEncoderTests.swift:1178-1197` |

`Headroom` is the one entry that depends on the OS: macOS 26 adds it to HEIC output, macOS 27 does
not (`Sources/CheapshotCore/Redact/ImageMetadata.swift:11-15`, `30`). `isHeadroomOne` refuses a
CFBoolean, a string and a dictionary, not only a wrong number
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:143-146`, pinned at
`Tests/CheapshotCoreTests/ImageEncoderTests.swift:1192-1194`).

### Allowed dictionaries and their keys

`allowedDictionaries` (`Sources/CheapshotCore/Redact/ImageMetadata.swift:36-42`) lists five
dictionaries, each with its own key set; a dictionary that is absent, or holds only listed keys,
is kept (`Sources/CheapshotCore/Redact/ImageMetadata.swift:128-133`):

| Dictionary | Keys kept | Test |
|---|---|---|
| `{TIFF}` | `Orientation`, `Compression`, `PhotometricInterpretation`, `ResolutionUnit`, `TileWidth`, `TileLength` | `Tests/CheapshotCoreTests/ImageEncoderTests.swift:437-442`; no test feeds a non-1 `Orientation` to the rule at `:133` |
| `{JFIF}` | `DensityUnit`, `JFIFVersion`, `XDensity`, `YDensity` | no direct test, only the clean-output walk of `Tests/CheapshotCoreTests/ImageEncoderTests.swift:437-444`, whose `keyset` line (`:444`) shows the real keys per format |
| `{PNG}` | `Chromaticities`, `Gamma`, `InterlaceType`, `sRGBIntent` | same walk (`Tests/CheapshotCoreTests/ImageEncoderTests.swift:437-442`) |
| `{GIF}` | `DelayTime`, `UnclampedDelayTime` | same walk; the source-side twin is pinned at `Tests/CheapshotCoreTests/ImageEncoderTests.swift:767-768` |
| `ContentLightLevelInfo` | `MaxContentLightLevel`, `MaxPicAverageLightLevel` | no direct test (HEIC-only key, written by no canvas here) |

A `{TIFF}` whose `Orientation` is not 1 adds `orientation` on top of the key check
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:133`). An unknown top-level key is `property`
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:135`, `242`; pinned at
`Tests/CheapshotCoreTests/ImageEncoderTests.swift:1196`).

### Container keys

`allowedContainer` (`Sources/CheapshotCore/Redact/ImageMetadata.swift:45`) keeps `FileSize`,
`CanAnimate`, `{FileContents}` and `{GIF}`, and `containerViolations` refuses any other key, a
`{GIF}` outside `allowedContainerGIF` (`:47`), and any wrong-typed value, never skipping it
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:268-280`; pinned at
`Tests/CheapshotCoreTests/ImageEncoderTests.swift:771-796`). Inside a HEIC's `{FileContents}`
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:288-306`) the exit keeps: one image, counted
both from `ImageCount` and from the `Images` list (`:291-295`), entries whose keys fall inside
`allowedFileContentsImage` (`:49-51`, `298`), an empty `ThumbnailImages` list (`:299-302`), and
`Orientation` 1 (`:303`). Every malformed shape is `container`, which is the fail-closed choice
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:284-285`, pinned at
`Tests/CheapshotCoreTests/ImageEncoderTests.swift:775-784`).

### XMP tags

Kept only when they mirror an allowed `{TIFF}` key: `allowedXMPTags` is `tiff:` plus each
`{TIFF}` key (`Sources/CheapshotCore/Redact/ImageMetadata.swift:56-58`), and the loop at
`Sources/CheapshotCore/Redact/ImageMetadata.swift:95-97` is the whole rule. No test feeds a stubbed
tag list through `violations`, so this specific mirror rule has no direct test; the tag reader
itself is `xmpTags` (`Sources/CheapshotCore/Redact/ImageMetadata.swift:255-263`), and the canary
suite shows the XMP headline does not survive the encode
(`Tests/CheapshotCoreTests/MetadataCanaryTests.swift:257-278`).

### What the PNG rebuild keeps

`rebuildPNG` (`Sources/CheapshotCore/Redact/ImageMetadata.swift:375-379`) writes a fresh file out
of the inflated rows, so what survives is exactly: the canvas size and the one layout (8-bit RGBA,
colour type 6, no interlace: `Sources/CheapshotCore/Redact/ImageMetadata.swift:428-432`), the
decoded pixels in one canonical straight colour per alpha
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:747-757`), a constant `sRGB` chunk with intent 0
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:393-395`, `489`), rows re-filtered by
`minimumSumFilter`, a function of the pixels alone
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:706-737`), and IDAT chunks of 64 KB
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:391`). Every byte is computed, never copied
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:483-492`). `pngStreamViolations`
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:382-384`) is the same walk without the rebuild.
The four kinds it can name: `png:size` (`:422`), `png:layout` (`:430-431`), `png:sizeCap`
(`:439`, cap at `:388`), `png:idat` (`:407`, `418`, `425`, `447`, `460`, `479`). A file already
known wrong is refused before anything is allocated
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:441-442`, pinned at
`Tests/CheapshotCoreTests/PNGStreamTests.swift:621`).

Pinned in `Tests/CheapshotCoreTests/PNGStreamTests.swift`: header guards one at a time (`:230`),
no final block (`:207`), stored-block NLEN (`:169`), empty-block and padding-bit carriers
(`:123`, `:134`, `:156`), size cap as its own kind (`:249`), the one accepted layout (`:261`),
pixels and chunks preserved (`:295`), filter types and free colour not surviving (`:366`, `:527`,
`:661`), the choice being a function of the pixels (`:444`, `:478`, `:687`), fixed chunks around
the rows (`:563`), and ImageIO's own output byte for byte (`:718`). Real ImageIO streams pass at
`Tests/CheapshotCoreTests/ImageEncoderTests.swift:916-939`.

### What the JPEG header read keeps

`jpegHeader` (`Sources/CheapshotCore/Redact/ImageMetadata.swift:792-818`) keeps two things: the
frame size, only from a `SOF0` or `SOF2` header (`:803-808`), and the ordered list of
length-bearing markers walked before it (`:811-815`), which is what the exit uses to refuse APP2
(`Sources/CheapshotCore/Redact/ImageEncoder.swift:204`). Any other stop is a nil frame, and a nil
frame counts as a size mismatch, never a pass
(`Sources/CheapshotCore/Redact/ImageMetadata.swift:788-791`;
`Sources/CheapshotCore/Redact/ImageEncoder.swift:196`; pinned at
`Tests/CheapshotCoreTests/ImageEncoderTests.swift:1041-1058`). `jpegFrameSize` (`:821`) is that
first value. APP2 is refused even when it holds a real sRGB profile, because the canvas needs none
(`Tests/CheapshotCoreTests/ImageEncoderTests.swift:973-1003`, and the profile never being written
for the canvas at `:1005-1038`; the JPEG exit's own twin at
`Tests/CheapshotCoreTests/JPEGExitTests.swift:158`).

### What the source reader reports

`kinds(in:)` (`Sources/CheapshotCore/Redact/ImageMetadata.swift:154-169`) plus
`propertyKinds(_:)` (`:183-198`) report these ten names, and only these (`:150-153`):

| Kind | Kept when | Line | Test |
|---|---|---|---|
| `frames` | more than one image | `Sources/CheapshotCore/Redact/ImageMetadata.swift:156` | `Tests/CheapshotCoreTests/ImageEncoderTests.swift:741` |
| `exif` | `{Exif}` with a key outside `structuralExif`, or any `{ExifAux}` | `:63`, `:186-:189` | `Tests/CheapshotCoreTests/ImageEncoderTests.swift:728-730`, `:764` |
| `maker` | a `MakerNote` key, or a `{Maker...}` dictionary | `:187`, `:193` | no direct test that it is reported (it is only in the known-name set at `Tests/CheapshotCoreTests/ImageEncoderTests.swift:732`); the drop is pinned at `Tests/CheapshotCLITests/StripMetadataTests.swift:94`, `Tests/CheapshotCoreTests/MetadataCanaryTests.swift:272` |
| `tiff` | `{TIFF}` with a key outside `structuralTIFF` | `:64`, `:190` | `Tests/CheapshotCoreTests/ImageEncoderTests.swift:728-730` |
| `gps` | a `{GPS}` dictionary | `:191` | `Tests/CheapshotCoreTests/ImageEncoderTests.swift:728-730`, `:554-581` |
| `iptc` | `{IPTC}` or `{8BIM}` | `:192` | `Tests/CheapshotCoreTests/ImageEncoderTests.swift:765` |
| `xmp` | a tag outside `exif:`, `exifEX:`, `tiff:` | `:161-163` | `Tests/CheapshotCoreTests/ImageEncoderTests.swift:728-730` |
| `text` | a `{PNG}` text key, or a `{GIF}` key outside `structuralGIF` | `:172-179`, `:194-195` | `Tests/CheapshotCoreTests/ImageEncoderTests.swift:747-757`, `:761-768` |
| `icc` | a `ProfileName` other than sRGB | `:196` | `Tests/CheapshotCoreTests/ImageEncoderTests.swift:744` |
| `thumbnail` | a stored image smaller than the decoded one, or a HEIC item list with a thumbnail | `:165-167`, `:309-315` | `Tests/CheapshotCoreTests/ImageEncoderTests.swift:728-730` |

`intValue` (`Sources/CheapshotCore/Redact/ImageMetadata.swift:318`) and `be32` (`:776-778`) are
plain readers with no direct test; every use above goes through them.

## What is dropped

1. **`{Exif}` in an output.** Not in `allowedDictionaries` on purpose: the Portable scrubbers drop
   the PNG `eXIf` chunk and the JPEG `APP1` segment, so any `Exif` that reaches the check is a
   violation named `exif` (`Sources/CheapshotCore/Redact/ImageMetadata.swift:33-35`, `135`, `240`;
   `Tests/CheapshotCoreTests/ImageEncoderTests.swift:542-552`).
2. **Every value.** Both readers return kind names only
   (`Sources/CheapshotCore/Redact/ImageMetadata.swift:6`); the GPS test asserts the thrown error's
   text does not even carry the coordinate (`Tests/CheapshotCoreTests/ImageEncoderTests.swift:569-573`,
   and the byte search in `Tests/CheapshotCoreTests/MetadataCanaryTests.swift:257-278`).
3. **Structural keys, on the source side only.** `structuralExif` (3 keys) and `structuralTIFF`
   (8 keys) are read but never reported, and a `{GIF}` dictionary inside `structuralGIF` (`:178`,
   `:195`) is not reported either, so a plain screenshot's `metadata_found` is empty
   (`Sources/CheapshotCore/Redact/ImageMetadata.swift:60-64`, `186`, `190`;
   `Tests/CheapshotCoreTests/ImageEncoderTests.swift:446`).
4. **Second frames and auxiliary images.** A frame count other than 1 is `frames`
   (`Sources/CheapshotCore/Redact/ImageMetadata.swift:79`), and each of the ten auxiliary types is
   named `aux:<name>` (`:82`, `:205-226`; `Tests/CheapshotCoreTests/ImageEncoderTests.swift:532-540`,
   `:503-530`). HEIC alpha is an auxiliary item, so a transparent canvas is refused as
   `heic:auxiliary` (`:297`, `:286-287`; `Tests/CheapshotCoreTests/MetadataCanaryTests.swift:280-296`).
5. **Embedded thumbnails.** The size trick plus the HEIC item list
   (`Sources/CheapshotCore/Redact/ImageMetadata.swift:103-108`, `299-302`;
   `Tests/CheapshotCoreTests/ImageEncoderTests.swift:450-469`, `:583-607`).
6. **Non-sRGB profiles, non-1 orientation, wrong sizes, non-1 headroom** as listed above
   (`Sources/CheapshotCore/Redact/ImageMetadata.swift:121-125`).
7. **XMP tags that do not mirror `{TIFF}`.** Named by namespace through `kindForXMPTag`: `gps` for
   `exif:GPS*`, else `exif`, `tiff`, or `xmp`
   (`Sources/CheapshotCore/Redact/ImageMetadata.swift:93-97`, `246-252`).
8. **Everything about the original PNG file that is not the canvas or the pixels**: the old deflate
   stream, the old per-row filter choices, the free colour bytes under partial alpha, and every
   other chunk (`Sources/CheapshotCore/Redact/ImageMetadata.swift:334-344`;
   `Tests/CheapshotCoreTests/PNGStreamTests.swift:366`, `:527`, `:661`, `:687`).
9. **Every JPEG APP2.** One before the frame header is refused, as is any segment the walk stops
   on before a `SOF0`/`SOF2` (`Sources/CheapshotCore/Redact/ImageMetadata.swift:803-815`;
   `Sources/CheapshotCore/Redact/ImageEncoder.swift:196`, `204`). One after the frame header is
   never seen by `jpegHeader`: the Portable strip drops it
   (`Sources/CheapshotPortable/Redact/MetadataScrubJPEG.swift:231-239`;
   `Sources/CheapshotCore/Redact/ImageEncoder.swift:202-203`).
10. **Extended attributes of the source**, because `Redact.publish` writes a new file; the canary
    test is the tripwire for a future copy or clone
    (`Tests/CheapshotCoreTests/MetadataCanaryTests.swift:11-14`, `:300-334`).

Two known limits are stated in the source and are not detected here: the PNG pixel values are not
compared with the canvas (`Sources/CheapshotCore/Redact/ImageMetadata.swift:346-347`), and bytes
appended after a HEIC or GIF, plus unknown GIF application extensions, are invisible to ImageIO's
parsed view (`Sources/CheapshotCore/Redact/ImageEncoder.swift:207-213`). The lossless pixel
seal closes the first one (`Tests/CheapshotCoreTests/ImageEncoderTests.swift:1073-1085`), and
`JPEGExit` is its JPEG twin (`:1061-1071`).

## Open questions

1. **Three small parts of the output allowlist have no direct test.** `{JFIF}` and the
   `tiff:`-mirror rule for XMP (`Sources/CheapshotCore/Redact/ImageMetadata.swift:38`, `56-58`)
   are covered only by the clean-output walk
   (`Tests/CheapshotCoreTests/ImageEncoderTests.swift:437-442`), and `ContentLightLevelInfo`
   (`:41`) not even by that, since no canvas here writes it (see the table above); `{TIFF}`,
   `{PNG}` and `{GIF}` lean on the same walk on the output side. No stub
   dictionary reaches `propertyViolations` for `{JFIF}` or `ContentLightLevelInfo`, and no stubbed tag list reaches the
   XMP loop. `propertyViolations` was split out so tests can feed it stubbed dictionaries
   (`Sources/CheapshotCore/Redact/ImageMetadata.swift:115`), and `containerViolations` takes a
   plain dictionary too (`:268`). Worth three stub cases?
2. **The structural lists duplicate the allowlist.** `structuralTIFF` is
   `allowedDictionaries["{TIFF}"]` plus two resolution keys
   (`Sources/CheapshotCore/Redact/ImageMetadata.swift:64`), so a new `{TIFF}` key lands in both by
   construction, but `structuralExif` is a hand-written trio (`:63`) with no shared source, and
   `structuralGIF` (`:178`) is hand-written beside `allowedDictionaries["{GIF}"]`. Should the
   three lists be one table with a flag column?
3. **`Orientation`'s value rule has no test.** All three `orientation` checks
   (`Sources/CheapshotCore/Redact/ImageMetadata.swift:121`, `133`, `303`) ride on the encoder
   always writing 1, and no stub test feeds a different number, unlike `Headroom`
   (`Tests/CheapshotCoreTests/ImageEncoderTests.swift:1178-1197`). The output-side `icc` branch
   (`Sources/CheapshotCore/Redact/ImageMetadata.swift:122`) is in the same state. Is a stub case
   worth it?
4. **`kindForDictionary`'s default `property` is a catch-all**
   (`Sources/CheapshotCore/Redact/ImageMetadata.swift:242`). It is the only name that does not say
   which namespace failed, and `:135` routes every unknown key there. Fine for a fail-closed list;
   worth splitting into `property` versus `dictionary` if a later reader wants the difference.
5. **The same-size thumbnail blind spot is format-dependent.** The size trick cannot see a
   thumbnail as large as the picture, which is why the HEIC item list is the second look
   (`Sources/CheapshotCore/Redact/ImageMetadata.swift:103-108`, `167`;
   `Tests/CheapshotCoreTests/ImageEncoderTests.swift:594-597`). A JPEG whose APP1 held a
   full-size thumbnail after the scrub is the remaining case; the single-SOI check covers it today
   (`Tests/CheapshotCoreTests/MetadataCanaryTests.swift:275`). Settled for now.
6. **`Headroom` is the only OS-version-sensitive allowlist entry**
   (`Sources/CheapshotCore/Redact/ImageMetadata.swift:11-15`). The stated contract is: a new key
   fails closed and the list is widened on purpose. Is that also the story for a future macOS that
   drops `Headroom` again, where the entry becomes dead but harmless?
