# Advisory review: PR #181, metadata canaries in every output format and the published file (CHE-70)

Reviewed commit: `aae62dd41f92e2cc7f648fdf6a415a0cab6823f1`, "Metadata canaries never reach any output format or the published file (CHE-70) (#181)", 2026-12-04.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the squash commit `aae62dd4` and the tree at origin/main `6f0ac742`. The commit changes one file, `Tests/CheapshotCoreTests/MetadataCanaryTests.swift` (348 lines added), and no source file. The line numbers below hold at `aae62dd4`, and that test file is unchanged at `6f0ac742`. No test was run for this review; it is read from the source. The file is wired into CI: `.github/workflows/ci.yml:63` runs the macOS suites, `MetadataCanaryTests` included, and `.github/workflows/ios-core.yml:47` runs the remaining CheapshotCoreTests on the iOS Simulator.

## Summary

PR #181 adds one test file and no production code. It builds a canary source in each of the six encoder formats, carrying fake GPS, make, model, software, capture date, IPTC city, XMP headline, EXIF user comment and, in JPEG, a magenta embedded thumbnail (`MetadataCanaryTests.swift:43-79`, `87-104`, `128-133`). It decodes each source through `ImageLoader`, encodes it into every writable format through `ImageEncoder.encode`, and searches the output bytes for every canary in ASCII, UTF-16LE and UTF-16BE (`MetadataCanaryTests.swift:51-61`, `257-278`). It also asserts that no output carries a thumbnail, no output holds magenta pixels, a JPEG output holds one SOI, and the parsed metadata tree holds no canary (`MetadataCanaryTests.swift:267-275`). Finally it tags a PNG source with `com.apple.metadata:kMDItemWhereFroms`, publishes an output next to it through `Redact.publish`, and asserts the published file carries no metadata attribute (`MetadataCanaryTests.swift:300-334`).

Both focus questions come out well at the product level. The commit touches only the test file, so it cannot mask or redact less than main: `ImageEncoder.encode` (`Sources/CheapshotCore/Redact/ImageEncoder.swift:58-69`) and `Redact.publish` (`Sources/CheapshotCore/Redact/Publish.swift:122-250`) are byte-for-byte unchanged, and the canary assertions run on bytes those two functions already returned after their own checks (`ImageEncoder.swift:167-218`, `ImageMetadata.swift:71-110`). A regression that copied metadata into an output would be refused by the encoder's allowlist before the canary assertion could run, so the test is a second, independent check rather than the only one. The fail-open paths I found are in the test's own measurement and skip logic, not in the product: a metadata-tree helper that treats "could not serialize" as clean (risk 2), and exact canary sets that are measured on one macOS and asserted on every macOS (risk 3).

## Correctness risks

1. **No source change, so no reduction in masking.** The commit adds one test file and edits nothing else (`git diff --stat aae62dd4~1 aae62dd4`: one file, 348 insertions). `ImageEncoder.encode` (`Sources/CheapshotCore/Redact/ImageEncoder.swift:58-69`) and `Redact.publish` (`Sources/CheapshotCore/Redact/Publish.swift:122-250`) are unchanged from the parent, so every range and every pixel main masked is still masked. The "cannot mask or redact less than main" focus question is met structurally, not by an assertion in this file.

2. **The metadata-tree check fails open when XMP serialization fails.** `canariesInMetadataTree` returns `[]` both when there is no metadata tree and when `CGImageMetadataCreateXMPData` returns nil for a tree that does exist (`Tests/CheapshotCoreTests/MetadataCanaryTests.swift:200-202`). The output-side assertion at `MetadataCanaryTests.swift:270` then treats that empty result as clean. The raw byte search at `MetadataCanaryTests.swift:266` and the encoder's own tag check (`Sources/CheapshotCore/Redact/ImageMetadata.swift:255-263`) still cover most leaks, but a HEIC or GIF output whose metadata is visible only through the parsed tree would pass in the unlikely case that ImageIO builds the tree yet cannot serialize it. The encoder runs the same tag check on every output before it returns (`Sources/CheapshotCore/Redact/ImageMetadata.swift:93-97`), so this is a weakness of the test, not of the product. The fix is to distinguish "no tree" from "tree that would not serialize", and fail on the second.

3. **macOS 27.2 measurements are asserted on every macOS, which may not hold on the macOS 26 CI image.** The per-format carry sets (`MetadataCanaryTests.swift:165-172`), the reformatted tree strings (`MetadataCanaryTests.swift:230-236`) and the latitude rationals (`MetadataCanaryTests.swift:44`) were measured on macOS 27.2. `ImageMetadata.swift:11-14` records the allowlist measured on 27.2 with the CI image at `macos-26-arm64`, so the suite asserts one OS version's ImageIO behaviour on another. If a different ImageIO writes another subset, the suite fails on CI (fail-closed but noisy) or, off macOS, is not checked at all (test gap 2).

4. **The HEIC probe defers a real failure to the tests.** The `catch` at `MetadataCanaryTests.swift:149-151` returns the full format list on any error that is not an `isHEICSkip` error, so a real HEIC failure on macOS is not reported at the probe and surfaces later inside a test. That is deliberate (the comment at `:150` says the tests hit it and fail) and fails closed, so this is a minor diagnostic point, not a defect.

5. **A thumbnail the same size as the picture is invisible to `hasThumbnail`.** The helper returns true only when ImageIO hands back dimensions different from the picture, or when a HEIC container lists `ThumbnailImages` (`MetadataCanaryTests.swift:187-195`). Only JPEG is pinned independently by its SOI count (`MetadataCanaryTests.swift:275`), so a same-size thumbnail in a TIFF, PNG or HEIC output would pass. The encoder's own check has the same limit (`Sources/CheapshotCore/Redact/ImageMetadata.swift:309-315`), so this is an inherited known limit, not a new one.

6. **The WhereFroms check sees only the metadata namespace.** The assertion filters names to `com.apple.metadata:` (`MetadataCanaryTests.swift:331-332`), so a future publish that copied another attribute (quarantine, FinderInfo) while stripping the metadata namespace would pass. Today `Redact.publish` writes a fresh file (`Sources/CheapshotCore/Redact/Publish.swift:154`, `198`, `227`), so no attribute is copied at all and the tripwire is sound.

## Test gaps

1. **Only the JPEG source is asserted to carry a thumbnail.** `MetadataCanaryTests.swift:245` pins the JPEG fixture, while the TIFF, PNG and HEIC sources are written with `kCGImageDestinationEmbedThumbnail: true` (`MetadataCanaryTests.swift:101`) but never checked for one. The "no output carries a thumbnail" assertion at `MetadataCanaryTests.swift:267` is therefore weaker for those `from` formats: nothing shows the source held a thumbnail, so a source that silently dropped it still passes the check.

2. **The exact source canary sets are skipped off macOS.** `MetadataCanaryTests.swift:221-237` asserts `mustCarry` and `treeWant` only when `ImageEncoderTests.isMac` is true (`Tests/CheapshotCoreTests/ImageEncoderTests.swift:134-138`), and the every-platform floor only requires one canary per source (`MetadataCanaryTests.swift:217-219`). On the iOS Simulator a source that kept one canary makes the output byte checks for the other canaries vacuous.

3. **Rewritten values are pinned to exactly three strings.** The tree search adds only `2001-02-03T04:05:06`, `12,20.736N` and `45,40.734W` (`MetadataCanaryTests.swift:204`). A GPS coordinate rewritten as decimal degrees or DMS text, or a date in another separator form, is invisible to both the raw byte search and the tree search, so that canary could survive in a rewritten form the test does not name. The property-level checks at `MetadataCanaryTests.swift:271-274` and the encoder's allowlist (`Sources/CheapshotCore/Redact/ImageMetadata.swift:71-110`) still cover the GPS, TIFF and EXIF dictionaries, so this is a narrowing of coverage, not an open hole.

4. **Longitude has no byte canary.** Only the latitude rationals are searched as bytes (`MetadataCanaryTests.swift:43-48`). If an output leaked longitude but not latitude, the byte search would miss it, though the tree search would still catch the named text form and the `{GPS}` property check (`MetadataCanaryTests.swift:272`) would catch any GPS dictionary.

5. **The GPS rational canary is one measured rationalisation.** `MetadataCanaryTests.swift:44` pins `12/1 20/1 4416/100`. On an ImageIO that writes another rationalisation the byte canary stops matching, and because the source-side exact-set assertion is macOS-only (`MetadataCanaryTests.swift:221`), the Simulator run would not notice that GPS is no longer pinned.

6. **The transparent case checks canaries only.** `MetadataCanaryTests.swift:294` asserts the byte search on each non-HEIC output, but not the thumbnail or parsed-tree checks that the main output test makes (`MetadataCanaryTests.swift:267-270`).

7. **The WhereFroms test tags one source format with one attribute.** It writes a PNG, sets `kMDItemWhereFroms` (`MetadataCanaryTests.swift:309-315`) and publishes only from that source. A publish regression that copied attributes from a JPEG or TIFF source, or copied a non-metadata attribute, is unpinned.

8. **The publish routes are not all covered by the attribute check.** The test reads the final name only (`MetadataCanaryTests.swift:320-335`); the temp file and the exclusive-create fallback (`Sources/CheapshotCore/Redact/Publish.swift:447-471`) are not checked for attributes. That is fine today because publish never copies an attribute, but it leaves a future route change unpinned.

## Follow-ups

1. **Make `canariesInMetadataTree` fail closed.** When `CGImageSourceCopyMetadataAtIndex` returns a tree and `CGImageMetadataCreateXMPData` returns nil, throw or record a failure instead of returning `[]`, so the output assertion at `MetadataCanaryTests.swift:270` cannot pass vacuously.

2. **Assert the thumbnail per source, not only for JPEG.** Check `hasThumbnail` on each `canarySource` result and fail when a source written with `kCGImageDestinationEmbedThumbnail: true` (`MetadataCanaryTests.swift:101`) carries none, so a source that silently drops its thumbnail fails instead of passing. Leave out only a format recorded as not keeping a thumbnail, so the output check at `MetadataCanaryTests.swift:267` is never vacuous.

3. **Widen the rewritten-value canaries.** Add a longitude byte canary, and search for a couple more GPS text forms (decimal degrees, DMS) and date forms, so a value ImageIO rewrites into a shape the test does not name is still caught.

4. **Pin the CI macOS version or relax the exact sets to a per-OS floor.** Either run the exact-set assertions only on the macOS version they were measured on, or record the measured sets per major OS and assert the matching one, so the suite does not fail on a CI image whose ImageIO differs from 27.2.

5. **Tag more than one source format and check every attribute namespace.** Set a second attribute (for example `com.apple.quarantine`) on the source and assert the published file carries neither it nor any `com.apple.metadata:` name, so a future copy route is caught even if it strips only the metadata namespace.

6. **Check the temp file and the exclusive-create route.** Add the same attribute assertions to the temp name during `verify` and to the file the fallback creates, so every publish route is covered, not only the link route the test currently exercises.

## Verdict

sound with follow-ups.

The commit adds tests only, so it cannot mask or redact less than main, and the assertions it makes are real ones: the canary byte search, the thumbnail and SOI checks, and the published-file attribute check all fail if the encoder or publish starts carrying metadata. The follow-ups are about how much the new test pins: a metadata-tree helper that returns clean on a serialization failure, source-side checks that are skipped off macOS, thumbnail presence that is asserted only for JPEG, and GPS and date values pinned to one measured representation.
