# Test gaps in the small Portable redact files

Advisory, read-only. Sources: `Sources/CheapshotPortable/Redact/BlankCheck.swift`,
`ImageFormat.swift`, `RedactDefaults.swift` and `RedactOutcome.swift`, against origin/main
`df614ee7`; line cites are anchored at this branch's base
`2fa5326`, where no cited file differs. Tests: `Tests/CheapshotPortableTests/BlankCheckTests.swift`,
`ImageFormatTests.swift`, `RedactDefaultsTests.swift` and `RedactOutcomeTests.swift`, read in
full. No test was written and no source was changed.

## Summary

The four files hold about 30 decision points between them. Three are not reached by any test.
The RedactOutcome decision table is fully pinned: `RedactOutcomeTests` walks 4096 fact
combinations (six Bools, and -1, 0, 1, 3 for each of the three counts) against six policies, and
every row, every gate, every short-circuit and both `preflight` reasons come out of that walk
plus the named per-row cases. RedactDefaults.swift is straight-line constants with one test that
pins all eleven members; it has no branches to miss.

The gaps are in two places. BlankCheck's per-channel `||` chain never reaches the green-only or
the blue-only arm, because every non-uniform fixture in `BlankCheckTests` differs from the first
pixel on red (channel 0) first, so the chain short-circuits before those disjuncts; only the
alpha arm gets its own true case by luck of the fixture order. ImageFormat's `output` default
policy argument (`policy: = RedactDefaults.webP`) is never used in its omitted form: every call
in `ImageFormatTests` passes a policy explicitly.

As the code stands, none of these arms paints less than main. The BlankCheck arms are the same
comparison on a different channel index, and the ImageFormat default is transitively pinned by
`RedactDefaultsTests` (`webP` is `.writePNG`) plus the explicit `.writePNG` calls. The risk in
all three is a regression no test would catch, not a current behavior difference.

## Branches covered

| Source branch | What it does | Test that reaches it |
|---|---|---|
| `Sources/CheapshotPortable/Redact/BlankCheck.swift:19` both arms | zero or negative width/height is not blank | `Tests/CheapshotPortableTests/BlankCheckTests.swift:86-89`; true arm from `:22-24` |
| `Sources/CheapshotPortable/Redact/BlankCheck.swift:21-22` | `overflow1` arm: the `width * height` product overflows | `Tests/CheapshotPortableTests/BlankCheckTests.swift:90`, and `:98` (the wrapping case overflows the same multiply) |
| `Sources/CheapshotPortable/Redact/BlankCheck.swift:23-24` `overflow2` arm | the times-4 product overflows | `Tests/CheapshotPortableTests/BlankCheckTests.swift:91-92` |
| `Sources/CheapshotPortable/Redact/BlankCheck.swift:24` `bytes == rgba.count` false arm | the size does not describe the buffer | `Tests/CheapshotPortableTests/BlankCheckTests.swift:83-85` (too many, too few, not a whole pixel) |
| `Sources/CheapshotPortable/Redact/BlankCheck.swift:28` both clamp directions | `tolerance: 0` tightens, `tolerance: 255` clamps to 2 | `Tests/CheapshotPortableTests/BlankCheckTests.swift:69` (tighten), `:74` and `:77` (clamp) |
| `Sources/CheapshotPortable/Redact/BlankCheck.swift:33` first disjunct true | red diff beyond the limit returns at the first such pixel | `Tests/CheapshotPortableTests/BlankCheckTests.swift:33`, `:41`, `:62`, `:74`, `:77` |
| `Sources/CheapshotPortable/Redact/BlankCheck.swift:34` second disjunct true | alpha diff beyond the limit, red/green/blue within it | `Tests/CheapshotPortableTests/BlankCheckTests.swift:65-66` ("alpha counts too") |
| `Sources/CheapshotPortable/Redact/BlankCheck.swift:32`, `:39` | loop end and the `true` return for a uniform buffer | `Tests/CheapshotPortableTests/BlankCheckTests.swift:22-24`, `:58` |
| `Sources/CheapshotPortable/Redact/ImageFormat.swift:21-26` both arms | `isLossy` true for jpeg/heic, false for png/tiff/gif/bmp | `Tests/CheapshotPortableTests/ImageFormatTests.swift:27` (set equality walks all six cases both ways) |
| `Sources/CheapshotPortable/Redact/ImageFormat.swift:31-37` | every writable extension, lower and upper case | `Tests/CheapshotPortableTests/ImageFormatTests.swift:9-21` |
| `Sources/CheapshotPortable/Redact/ImageFormat.swift:38` default arm | `forExtension` returns nil for anything else | `Tests/CheapshotPortableTests/ImageFormatTests.swift:31-32`, `:39-43` |
| `Sources/CheapshotPortable/Redact/ImageFormat.swift:64-65` | a writable source is written as itself, extension lowercased, under both policies | `Tests/CheapshotPortableTests/ImageFormatTests.swift:17-23` (`:22` pins "JPEG" staying "jpeg") |
| `Sources/CheapshotPortable/Redact/ImageFormat.swift:67` guard arm | an unknown extension is nil under both policies | `Tests/CheapshotPortableTests/ImageFormatTests.swift:39-43` |
| `Sources/CheapshotPortable/Redact/ImageFormat.swift:69` | a read-only type becomes a converted PNG under `.writePNG` | `Tests/CheapshotPortableTests/ImageFormatTests.swift:31-34` (includes "WEBP", "Heif") |
| `Sources/CheapshotPortable/Redact/ImageFormat.swift:70` | a read-only type is nil under `.refuse` | `Tests/CheapshotPortableTests/ImageFormatTests.swift:35` |
| `Sources/CheapshotPortable/Redact/RedactDefaults.swift:19-31` | the Q1 to Q4 picks and the five shared numbers | `Tests/CheapshotPortableTests/RedactDefaultsTests.swift:8-18` (all nine constants) |
| `Sources/CheapshotPortable/Redact/RedactDefaults.swift:50-52` | the two named `RedactPolicy` values | `Tests/CheapshotPortableTests/RedactDefaultsTests.swift:21-22`; both inits run again through `RedactOutcomeTests` |
| `Sources/CheapshotPortable/Redact/RedactOutcome.swift:55-58` | `isWritable` both arms | `Tests/CheapshotPortableTests/RedactOutcomeTests.swift:108-109` |
| `Sources/CheapshotPortable/Redact/RedactOutcome.swift:61`, `:64-69` | `status`, and `reason` on both the written and refused arms | `Tests/CheapshotPortableTests/RedactOutcomeTests.swift:104-107`, `:237` |
| `Sources/CheapshotPortable/Redact/RedactOutcome.swift:77-79` | `unreadShape`: screenshot-like arm, retried-only arm (`CHE-214`), false arms from counts | `Tests/CheapshotPortableTests/RedactOutcomeTests.swift:62` (shot), `:231` (retried-only), `:220` and `:218` (false arms); all 8 conjunct combinations in the `:19-32` walk |
| `Sources/CheapshotPortable/Redact/RedactOutcome.swift:83-85` | `blankAllowed`: blank true/false, `anyPassLineCount` zero/nonzero, policy `.write`/`.refuse` | `Tests/CheapshotPortableTests/RedactOutcomeTests.swift:74` (all true), `:62` (not blank), `:77` (lines seen), `:64` (policy refuses) |
| `Sources/CheapshotPortable/Redact/RedactOutcome.swift:95-98` | `hasMalformedFacts`, each of the four disjuncts | `Tests/CheapshotPortableTests/RedactOutcomeTests.swift:80` (boxes), `:81` (checked), `:82` (anyPass), `:164-174` (anyPass below checked) |
| `Sources/CheapshotPortable/Redact/RedactOutcome.swift:102-113` | `preflight`: malformed first, row 1 refusal, row 1 shape let through by blank, row 2 `no_text`, and the nil fall-through | `Tests/CheapshotPortableTests/RedactOutcomeTests.swift:167`, `:62`, `:74`, `:67`/`:170`, and `:292-308` (every fact and policy: preflight only ever refuses, and rows 1 and 2 are never missed by it) |
| `Sources/CheapshotPortable/Redact/RedactOutcome.swift:117-134` | `decide` rows 1 to 9, both arms of each gate and of rows 6 to 8, and the first-match order | `Tests/CheapshotPortableTests/RedactOutcomeTests.swift:60-110` (one case per row plus ordering), `:114-127` and `:179-199` (the 4096 by 6 walk), `:204-239` (mask gate), `:243-258` (blank never writes under refuse policies), `:261-273` (row 8 both arms, and a photo with lines seen falls to row 9), `:278-288` (retried empty photo) |

## Branches with no test

| Source branch | Why no test reaches it |
|---|---|
| `Sources/CheapshotPortable/Redact/BlankCheck.swift:33`, second disjunct true (green) | The green-only arm of the channel chain. Every non-uniform fixture differs from the first pixel on red first, so the `\|\|` returns at the first disjunct: `BlankCheckTests.swift:33` and `:41` use (30,30,30,255) and (242,242,242,255), `:62` and `:77` set red only. The noise buffer at `:50-57` keeps all four channels within 2, so at the default tolerance it trips no arm; at `tolerance: 0` (`:69`) its second pixel (red 126 against 128) trips the red arm first. No fixture has red within the limit and green beyond it. |
| `Sources/CheapshotPortable/Redact/BlankCheck.swift:34`, first disjunct true (blue) | The blue-only arm, same short-circuit reason. The fixtures that trip an arm later in the chain set red first or trip red itself; nothing isolates blue. Only alpha (`:65-66`) gets an isolated arm. |
| `Sources/CheapshotPortable/Redact/ImageFormat.swift:61-62`, omitted `policy` argument | The default value `policy: UnwritableFormatPolicy = RedactDefaults.webP`. Every call in `ImageFormatTests.swift` (`:18-20`, `:22`, `:33-35`, `:41-42`) passes a policy explicitly, so no test exercises the wiring that sends an omitted argument to `RedactDefaults.webP`. No production caller omits it either: `Sources/CheapshotCore/Redact/Redact.swift:498` and `Sources/CheapshotPortable/Redact/OutputNaming.swift:104` both pass a policy. The value itself is pinned (`RedactDefaultsTests.swift:11`) and both arms run with explicit policies; only the default path is unproven. |

Scope of the BlankCheck rows: the two arms have no fixture in `BlankCheckTests`. Core tests also
reach `isBlank` indirectly through `Sources/CheapshotCore/Redact/Redact.swift:657` and
`Sources/CheapshotCore/Redact/RedactPDF.swift:324` on drawn canvases; those were not traced pixel
by pixel, so an incidental hit is possible, but no test asserts either arm.

Not gaps, stated for completeness. `RedactDefaults.swift` is straight-line constants with no
branching, and `RedactDefaultsTests` pins all eleven members. `RedactOutcome.swift` has no
unreached arm: the per-row cases plus the 4096 by 6 walk in `RedactOutcomeTests` cover every
conjunct, disjunct, gate order and policy switch listed above.

## Follow-ups

All three fit in the existing test files; none needs a source change.

1. Add `testGreenOnlyChannelDiffBeyondToleranceIsNotBlank` to
   `Tests/CheapshotPortableTests/BlankCheckTests.swift`: on the 64 by 48 base
   (128,128,128,200) used at `:48`, set one pixel to (128,131,128,200) (red equal, green plus 3)
   and assert not blank. Covers `BlankCheck.swift:33`'s green arm.
2. Add `testBlueOnlyChannelDiffBeyondToleranceIsNotBlank` to the same file: same base, one pixel
   (128,128,131,200) (red and green equal, blue plus 3), assert not blank. Covers
   `BlankCheck.swift:34`'s blue arm. The chain reaches it in order once red and green are equal.
3. Add `testOutputDefaultPolicyIsTheQ4Pick` to
   `Tests/CheapshotPortableTests/ImageFormatTests.swift`: call
   `ImageFormat.output(forSourceExtension:)` with the argument omitted, assert "webp" gives the
   same result as the call with `policy: RedactDefaults.webP` and "txt" gives nil. Pins
   `ImageFormat.swift:61-62`'s default wiring. No hard-coded converted-PNG assertion, so if the Q4
   pick ever flips, `RedactDefaultsTests.swift:11` moves with it and this test follows
   automatically.
