# Review: PR #160 (CHE-66), the image encoder exit and JPEGExit

Advisory review of the merged squash commit `973bc57e` ("redact: add the image encoder exit, with every JPEG sealed by JPEGExit (CHE-66)"). Read-only: no source or test file changed. Line numbers are from that commit, which is identical to the current tree for every file cited.

## Summary

The commit adds `ImageEncoder` (`Sources/CheapshotCore/Redact/ImageEncoder.swift`), the JPEG and PNG helpers in `ImageMetadata` (`Sources/CheapshotCore/Redact/ImageMetadata.swift`), a comment-only change in `Sources/CheapshotCore/Redact/JPEGExit.swift` (its header now names `ImageEncoder.encode` as the caller; the code of `sealed` is unchanged), and the tests (`Tests/CheapshotCoreTests/ImageEncoderTests.swift`, `Tests/CheapshotCoreTests/PNGStreamTests.swift`). The review question is whether any image encoder exit can return bytes that JPEGExit did not seal, including error and large-input paths.

For JPEG the answer is no. `ImageEncoder.encode` has one JPEG return path, `ImageEncoder.swift:65`, which calls `sealJPEG`. `sealJPEG` (`ImageEncoder.swift:124-130`) returns only the `Data` that `JPEGExit.sealed` returns. `JPEGExit.sealed` makes its own stripped encode from the approved canvas (`JPEGExit.swift:59-60`), refuses unless the candidate's stripped bytes equal it (`JPEGExit.swift:61`), and returns that reference, never the candidate's bytes (`JPEGExit.swift:62`). Every refusal throws before a return, and `sealJPEG` turns a `Refusal` into `Failure.metadataCheck` with no bytes (`ImageEncoder.swift:126-127`). The exit table:

| Format | Return path | Sealed by JPEGExit |
|---|---|---|
| jpeg | `ImageEncoder.swift:65` | yes, the reference encode only |
| png, tiff, bmp | `ImageEncoder.swift:66` | no, lossless pixel seal; TIFF and BMP also must equal ImageIO's own encode, PNG is rebuilt from its pixels |
| heic, gif | `ImageEncoder.swift:67` | no, documented known limit |

The other formats are outside the JPEG question. PNG, TIFF and BMP are held by `sealLossless` (`ImageEncoder.swift:85-101`), and HEIC and GIF return the checked bytes unsealed by design, with appended bytes named as a known limit (`ImageEncoder.swift:206-212`).

One scope correction: `JPEGExit.sealed` is also `public` (`JPEGExit.swift:48`), so the sealing guarantee holds for direct callers too, but that surface skips `ImageMetadata.violations`, the ImageIO allowlist that only `scrubAndCheck` runs (`ImageEncoder.swift:214`). No production code calls either entry outside tests today.

## Correctness risks

1. Premultiplied canvas trust. `isApprovedCanvas` accepts `.premultipliedLast` and `.premultipliedFirst` without checking that colour is at or below alpha (`JPEGExit.swift:90-97`, rationale at `JPEGExit.swift:75-89`). Byte equality cannot see a colour-above-alpha value because both encodes come from the same canvas. The `ImageEncoder` path does not escape this: `sRGBCanvas` draws the caller's image under the default blend mode onto a zeroed premultipliedLast canvas (`ImageEncoder.swift:269-280`), the same shape the comment flags for `Masker.paint`. Measured in the morning review with a standalone CoreGraphics probe of that redraw: colour under alpha 0 is dropped (a source pixel `(200,10,30,0)` comes out `(0,0,0,0)`), but colour above a partial alpha survives (`(250,0,0,128)` comes out unchanged). For JPEG, ImageIO flattens alpha, which should saturate any channel above alpha rather than carry it (read, not proven), and nothing in production calls `encode` yet, so this is not a leak today. The risk is a future caller, which the comment names as `Masker.paint`, drawing an untrusted image onto a zeroed premultipliedLast canvas (`JPEGExit.swift:83-85`). Until a pixel check exists, the engine rebase must keep untrusted pixels out of premultiplied canvases.

2. The size cap is not checked before ImageIO. `encode` builds the canvas and runs `rawEncoder` (`ImageEncoder.swift:60-62`) before anything compares the size with the 1 to 65,535 bound in `isApprovedCanvas` (`JPEGExit.swift:93`). In practice ImageIO refuses first: measured in the morning review, a 65,535 x 1 JPEG encodes and a 65,536 x 1 one fails `CGImageDestinationFinalize`, so `rawEncode` throws `Failure.encode("ImageIO could not write the jpeg file")` (`ImageEncoder.swift:149-150`) and neither `jpeg:size` (`ImageEncoder.swift:195`) nor `jpeg:canvas` (`JPEGExit.swift:49`) is reached. A very large canvas can also fail earlier, at `sRGBCanvas` (`ImageEncoder.swift:271-275`). Every one of these throws and returns no bytes, so the large-input path fails closed; the cost is the canvas and the attempted encode.

3. A non-`Refusal` error escapes. `sealJPEG` catches only `JPEGExit.Refusal` (`ImageEncoder.swift:126`). `JPEGExit.sealed` throws only `Refusal` today (`JPEGExit.swift:49-62`), so this is latent, but if a future line in `sealed` throws another error type, `ImageEncoder.encode` propagates a non-`Failure` error and a caller that matches `ImageEncoder.Failure` will not recognize it. No bytes escape, because a throw returns nothing.

4. The equality guard cannot be exercised through `encode`. `sealJPEG` guards `sealed == checked` (`ImageEncoder.swift:129`). In production both `scrubAndCheck` and `JPEGExit.sealed` call the same `MetadataScrubJPEG.strip` default (`ImageEncoder.swift:169`, `JPEGExit.swift:53` and `60`), so the guard is always true when `sealed` returns. It protects a future divergence in the two strip paths, but `encode` exposes no strip seam, so no test reaches the guard through the public entry.

5. The public surface is weaker than the encoder path. `JPEGExit.sealed` is `public` (`JPEGExit.swift:48`) and does not run `ImageMetadata.violations`, the ImageIO allowlist (`ImageEncoder.swift:214` runs it, `JPEGExit.swift:48-63` does not). A direct caller gets bytes that passed strip, check and verify, but not the property allowlist. The reference is ImageIO's own encode with two properties, so the allowlist would pass it, but the public surface invites a caller that skips the stronger path.

6. Determinism is a process-local assumption. The exit relies on ImageIO producing identical bytes for the same canvas and quality (`JPEGExit.swift:16-18`). `JPEGExitTests.testImageIOEncodeIsDeterministic` (`Tests/CheapshotCoreTests/JPEGExitTests.swift:103-130`) proves it on this OS, but an OS update that changes the encoder turns every JPEG into `jpeg:rebuild`. That is fail-closed, so not a leak, but a total availability failure for JPEG output.

## Test gaps

1. No size-boundary test for `isApprovedCanvas` (`JPEGExit.swift:93`). The exit tests use 1, 37x23, 96x64, 300x200 and 1000x750 (`Tests/CheapshotCoreTests/JPEGExitTests.swift:136`) and 4096x4096 (`Tests/CheapshotCoreTests/JPEGExitTests.swift:106`), but never 0, 65,535 or 65,536.

2. No public-entry test for a canvas over 65,535 a side. The largest JPEG through `ImageEncoder.encode` is 1600x1200 (`Tests/CheapshotCoreTests/ImageEncoderTests.swift:332`), so the refusal of an oversized input (today `Failure.encode` from ImageIO, see risk 2) is never exercised end to end.

3. No test for the ImageIO failure path. `JPEGExit.encode` refuses when `CGImageDestinationFinalize` fails (`JPEGExit.swift:109`), and `sealJPEG` converts that to `jpeg:encode` (`ImageEncoder.swift:126-127`). No test makes ImageIO fail, so the `jpeg:encode` refusal is unproven at either level.

4. No test reaches `sealJPEG`'s `sealed == checked` guard (`ImageEncoder.swift:129`). The stripper seam tests (`Tests/CheapshotCoreTests/ImageEncoderTests.swift:614-636` and `:988`) call `scrubAndCheck` directly and never enter `sealJPEG`.

5. No encoder-level test for a same-canvas candidate at another quality. `JPEGExitTests` covers it at `JPEGExit.sealed` (`Tests/CheapshotCoreTests/JPEGExitTests.swift:275-277`), but `ImageEncoder.encode` only tests the different-picture case (`Tests/CheapshotCoreTests/ImageEncoderTests.swift:995-1005`) and the honest case (`Tests/CheapshotCoreTests/ImageEncoderTests.swift:1092-1107`).

6. The two property builders are pinned together only indirectly. `JPEGExit.encode` hard-codes its two destination properties (`JPEGExit.swift:106-107`) and `ImageEncoder.rawEncode` builds them through `destinationProperties` (`ImageEncoder.swift:233-236`). `testDestinationPropertiesAreQualityAndNoThumbnailOnly` (`Tests/CheapshotCoreTests/ImageEncoderTests.swift:582-592`) checks only the latter's keys. Every successful JPEG through `ImageEncoder.encode` does prove the two give equal stripped bytes, since the exit refuses anything else, and `testJPEGOutputIsTheExitsOwnEncodeOfTheCanvas` (`Tests/CheapshotCoreTests/ImageEncoderTests.swift:1092-1104`) asserts it directly; what is missing is a test that names the property dictionaries themselves as equal.

7. No test documents the HEIC and GIF unsealed return. `ImageEncoder.swift:67` returns the checked bytes for HEIC and GIF, and appended bytes are named as a known limit (`ImageEncoder.swift:206-212`), but no test shows that bytes appended after a HEIC or GIF pass.

## Follow-ups

- Add a pixel validity check to `isApprovedCanvas` (no colour channel above alpha) or make every canvas opaque-filled before it reaches the exit. This closes the `Masker.paint` risk in item 1 of Correctness risks.
- Check the 1 to 65,535 size bound in `encode` before `rawEncoder`, so an oversized canvas is refused by name (`jpeg:canvas`) rather than as a generic ImageIO `Failure.encode`.
- Give `sealJPEG` a generic catch that maps any error to `Failure.metadataCheck(["jpeg:encode"])`, so a future non-`Refusal` throw cannot escape as an untyped error.
- Share one destination-properties builder between `JPEGExit.encode` and `ImageEncoder.rawEncode`, so a property change in one place cannot make every JPEG fail with `jpeg:rebuild`.
- Add tests for the size boundaries (0, 65,535, 65,536), an oversized canvas through `ImageEncoder.encode`, and an ImageIO failure on the JPEG exit.
- Add a test that reaches `sealJPEG`'s `sealed == checked` guard, either by plumbing the `stripJPEG` seam through `encode` or by testing `sealJPEG` directly.
- Document the HEIC and GIF appended-byte limit with a test that pins the current pass behavior, so a later widening is a visible change.

## Verdict

sound with follow-ups

The JPEG exit seals every byte it returns on the `ImageEncoder.encode` path: the only JPEG return is the reference encode, and every refusal returns no bytes. The remaining items are the documented premultiplied-canvas trust (which the encoder's own redraw inherits, see risk 1), a large-input path that fails closed through ImageIO rather than by name, a latent untyped-error path, and test gaps around the size boundary and ImageIO failure. None of them lets unsealed bytes out today.
