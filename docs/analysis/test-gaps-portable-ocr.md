# Test gaps: Portable OCR Bands, Layout and ReadCoverage

Advisory, read-only. No source or test was changed for this report. It maps every
decision point in `Sources/CheapshotPortable/OCR/Bands.swift`,
`Sources/CheapshotPortable/OCR/Layout.swift` and
`Sources/CheapshotPortable/OCR/ReadCoverage.swift` to the test that reaches it, or
records that none does. Scope: built on main `f9e4fb7c` (DeepSeek build) and checked by the
Claude review against the current tree origin/main `e5a2ec19`; the three source files and their
portable tests did not change between the two, and the two `OCR.swift` call sites cited below
were moved to their `e5a2ec19` lines.

Overlap: `docs/analysis/test-gaps-tokens-layout.md` (CHE-567) already covers `Layout.swift` and
`ReadCoverage.swift`, and its gap list agrees with this one where they meet (its items 1 to 9 and
the unreachable arms in its item 10). The part new here is `Bands.swift`; the Layout and
ReadCoverage rows below are kept as a cross-check and cite that doc where it says more.

## Summary

Three files, 709 source lines, about 120 decision points. Most are covered by the
deterministic portable suites (`BandsTests`, `BandsDifferentialTests`, `LayoutTests`,
`LayoutPitchTests`, `LayoutMainOracleTests`, `ReadCoverageTests`,
`ReadCoverageDifferentialTests`) and by the mask and pipeline tests that call these
types through production paths.

Gaps found (after the review):

- 17 decision points have no deterministic test.
- 10 are real gaps a test could close (listed with a test idea under Follow-ups).
- 5 are defensive checks that cannot fire given the code above them (documented as
  unreachable, not as a coverage failure).
- 1 branch is reached only by the seeded fuzz, with no deterministic test pinning the
  outcome (`readingOrder`'s top tie-break).
- 1 compile-time arm (`Layout.edges` off Apple) never runs on macOS; it runs only in the
  non-gating Windows CI step (`.github/workflows/ci.yml:230`).
- `ReadCoverage.usableCount` has no direct portable test, though production uses it
  (`Sources/CheapshotCore/OCR/OCR.swift:324`). The core suite reaches it deterministically,
  with no Vision call: `OCRRetryTests` drives `OCR.checked` through stub passes into `OCR.keep`
  (`Tests/CheapshotCoreTests/OCRRetryTests.swift:265-309`), with probes at and below `minProbe`.

No gap is a defect found by this read: each is a missing test. Most sit in input sanitation
or in `Layout` paths that masking does not depend on (mask paints every rendered line whatever
its fence flag). The `Bands.merge` and `coveredShare` gaps are on the masking path, since they
decide what reaches the page or `alternates`; none of them is shown to be wrong.

## Branches covered

### Bands.swift

| Branch | Source | Reached by |
|---|---|---|
| `plan` guard passes (`imageHeight > bandHeight`, `bandHeight > overlap`) | `Sources/CheapshotPortable/OCR/Bands.swift:34` | `Tests/CheapshotPortableTests/BandsTests.swift:23` |
| `plan` guard fails because the image fits one band | `Sources/CheapshotPortable/OCR/Bands.swift:34` | `Tests/CheapshotPortableTests/BandsTests.swift:20` |
| `plan` loop body appends a top | `Sources/CheapshotPortable/OCR/Bands.swift:37` | `Tests/CheapshotPortableTests/BandsTests.swift:28` |
| `plan` loop exit then bottom anchor | `Sources/CheapshotPortable/OCR/Bands.swift:41` | `Tests/CheapshotPortableTests/BandsTests.swift:30` |
| `isCut` top interior edge, box inside the edge margin | `Sources/CheapshotPortable/OCR/Bands.swift:50` | `Tests/CheapshotPortableTests/BandsTests.swift:109` |
| `isCut` bottom interior edge, box inside the edge margin | `Sources/CheapshotPortable/OCR/Bands.swift:50` | `Tests/CheapshotPortableTests/BandsTests.swift:143` |
| `isCut` both interior flags false (image top edge) | `Sources/CheapshotPortable/OCR/Bands.swift:49` | `Tests/CheapshotPortableTests/BandsTests.swift:370` |
| `isCut` both interior flags false (image bottom edge) | `Sources/CheapshotPortable/OCR/Bands.swift:49` | `Tests/CheapshotPortableTests/BandsTests.swift:371` |
| `isCut` neither margin test fires | `Sources/CheapshotPortable/OCR/Bands.swift:50` | `Tests/CheapshotPortableTests/BandsTests.swift:59` |
| `merge` empty bands list (identity) | `Sources/CheapshotPortable/OCR/Bands.swift:94` | `Tests/CheapshotPortableTests/BandsTests.swift:71` |
| `merge` cut band line diverted to `cut` | `Sources/CheapshotPortable/OCR/Bands.swift:100` | `Tests/CheapshotPortableTests/BandsTests.swift:125` |
| `merge` rule 3 add path (`coveredShare < 0.5`) | `Sources/CheapshotPortable/OCR/Bands.swift:104` | `Tests/CheapshotPortableTests/BandsTests.swift:101` |
| `merge` rule 3 covered path (`coveredShare >= 0.5`) | `Sources/CheapshotPortable/OCR/Bands.swift:104` | `Tests/CheapshotPortableTests/BandsTests.swift:83` |
| `merge` covered line with different text goes to alternates | `Sources/CheapshotPortable/OCR/Bands.swift:105` | `Tests/CheapshotPortableTests/BandsTests.swift:85` |
| `merge` covered line with exact text and overlap adds nothing | `Sources/CheapshotPortable/OCR/Bands.swift:105` | `Tests/CheapshotPortableTests/BandsTests.swift:82` |
| `merge` fresh line recorded with its margin | `Sources/CheapshotPortable/OCR/Bands.swift:110` | `Tests/CheapshotPortableTests/BandsTests.swift:101` |
| `merge` `onRows` true, new line joins an earlier one | `Sources/CheapshotPortable/OCR/Bands.swift:127` | `Tests/CheapshotPortableTests/BandsTests.swift:207` |
| `merge` `onRows` false, tall box decided alone | `Sources/CheapshotPortable/OCR/Bands.swift:127` | `Tests/CheapshotPortableTests/BandsTests.swift:318` |
| `merge` owner already set, groups union | `Sources/CheapshotPortable/OCR/Bands.swift:128` | `Tests/CheapshotPortableTests/BandsTests.swift:243` |
| `merge` owner unset, first fresh line claims the earlier one | `Sources/CheapshotPortable/OCR/Bands.swift:128` | `Tests/CheapshotPortableTests/BandsTests.swift:243` |
| `merge` group with no earlier overlap is appended | `Sources/CheapshotPortable/OCR/Bands.swift:138` | `Tests/CheapshotPortableTests/BandsTests.swift:101` |
| `merge` group with an earlier overlap is decided | `Sources/CheapshotPortable/OCR/Bands.swift:138` | `Tests/CheapshotPortableTests/BandsTests.swift:207` |
| `merge` winning group replaces the earlier lines | `Sources/CheapshotPortable/OCR/Bands.swift:146` | `Tests/CheapshotPortableTests/BandsTests.swift:207` |
| `merge` losing group keeps the earlier lines | `Sources/CheapshotPortable/OCR/Bands.swift:146` | `Tests/CheapshotPortableTests/BandsTests.swift:227` |
| `merge` removed list dedupes an earlier line won twice | `Sources/CheapshotPortable/OCR/Bands.swift:147` | `Tests/CheapshotPortableTests/BandsTests.swift:358` |
| `merge` losing new line whose text matches an earlier line is not an alternate | `Sources/CheapshotPortable/OCR/Bands.swift:151` | `Tests/CheapshotPortableTests/BandsTests.swift:173` |
| `merge` losing new line with different text becomes an alternate | `Sources/CheapshotPortable/OCR/Bands.swift:151` | `Tests/CheapshotPortableTests/BandsTests.swift:207` |
| `merge` duplicate winner detection | `Sources/CheapshotPortable/OCR/Bands.swift:160` | `Tests/CheapshotPortableTests/BandsTests.swift:346` |
| `merge` duplicate winner demoted to alternate | `Sources/CheapshotPortable/OCR/Bands.swift:168` | `Tests/CheapshotPortableTests/BandsTests.swift:346` |
| `merge` removed line suppressed when a winner overlapping it carries its exact text | `Sources/CheapshotPortable/OCR/Bands.swift:173` | `Tests/CheapshotPortableTests/BandsTests.swift:147` (band 1's `pair begins here` beats band 0's identical reading; `alternates == []` at `BandsTests.swift:150`) |
| `merge` removed line becomes an alternate | `Sources/CheapshotPortable/OCR/Bands.swift:173` | `Tests/CheapshotPortableTests/BandsTests.swift:358` |
| `merge` winning group insertion replaces its first line | `Sources/CheapshotPortable/OCR/Bands.swift:178` | `Tests/CheapshotPortableTests/BandsTests.swift:252` |
| `merge` appended winners follow in band order | `Sources/CheapshotPortable/OCR/Bands.swift:181` | `Tests/CheapshotPortableTests/BandsTests.swift:101` |
| `merge` rule 5 fragment not covered is kept at confidence 0 | `Sources/CheapshotPortable/OCR/Bands.swift:185` | `Tests/CheapshotPortableTests/BandsTests.swift:131` |
| `merge` rule 5 fragment already covered is dropped | `Sources/CheapshotPortable/OCR/Bands.swift:185` | `Tests/CheapshotPortableTests/BandsTests.swift:112` |
| `coveredShare` null (disjoint) intersection dropped | `Sources/CheapshotPortable/OCR/Bands.swift:199` | `Tests/CheapshotPortableTests/BandsTests.swift:91` |
| `coveredShare` ratio returned | `Sources/CheapshotPortable/OCR/Bands.swift:201` | `Tests/CheapshotPortableTests/BandsTests.swift:101` |
| `overlaps` true and false | `Sources/CheapshotPortable/OCR/Bands.swift:207` | `Tests/CheapshotPortableTests/BandsTests.swift:82`, `Tests/CheapshotPortableTests/BandsDifferentialTests.swift:106` |
| `onRows` true and false | `Sources/CheapshotPortable/OCR/Bands.swift:214` | `Tests/CheapshotPortableTests/BandsTests.swift:318` |
| `overlapsHalf` guard false (no intersection) | `Sources/CheapshotPortable/OCR/Bands.swift:220` | `Tests/CheapshotPortableTests/BandsDifferentialTests.swift:106` |
| `overlapsHalf` true | `Sources/CheapshotPortable/OCR/Bands.swift:221` | `Tests/CheapshotPortableTests/BandsTests.swift:358` |

### Layout.swift

| Branch | Source | Reached by |
|---|---|---|
| `cellWidth` rejects lines under 4 characters | `Sources/CheapshotPortable/OCR/Layout.swift:91` | `Tests/CheapshotPortableTests/LayoutTests.swift:12` |
| `cellWidth` measured field wins | `Sources/CheapshotPortable/OCR/Layout.swift:92` | `Tests/CheapshotPortableTests/LayoutTests.swift:402` |
| `cellWidth` falls back to width over count | `Sources/CheapshotPortable/OCR/Layout.swift:92` | `Tests/CheapshotPortableTests/LayoutTests.swift:404` |
| `cellWidth` rejects a zero-width box | `Sources/CheapshotPortable/OCR/Layout.swift:93` | `Tests/CheapshotPortableTests/LayoutTests.swift:13` |
| `vote` vetoes high word variation | `Sources/CheapshotPortable/OCR/Layout.swift:101` | `Tests/CheapshotPortableTests/LayoutTests.swift:394` |
| `vote` accepts low variation | `Sources/CheapshotPortable/OCR/Layout.swift:101` | `Tests/CheapshotPortableTests/LayoutTests.swift:396` |
| `vote` keeps the no-measurement behaviour | `Sources/CheapshotPortable/OCR/Layout.swift:101` | `Tests/CheapshotPortableTests/LayoutTests.swift:432` |
| `rowPitch` empty input returns 1 | `Sources/CheapshotPortable/OCR/Layout.swift:108` | `Tests/CheapshotPortableTests/LayoutPitchTests.swift:26` |
| `rowPitch` all zero heights returns 1 | `Sources/CheapshotPortable/OCR/Layout.swift:108` | `Tests/CheapshotPortableTests/LayoutPitchTests.swift:30` |
| `rowPitch` median returned | `Sources/CheapshotPortable/OCR/Layout.swift:110` | `Tests/CheapshotPortableTests/LayoutPitchTests.swift:34` |
| `edges` CoreGraphics arm | `Sources/CheapshotPortable/OCR/Layout.swift:132` | `Tests/CheapshotPortableTests/LayoutMainOracleTests.swift:159` |
| `storedEdges` negative width standardized | `Sources/CheapshotPortable/OCR/Layout.swift:143` | `Tests/CheapshotPortableTests/LayoutTests.swift:646` |
| `storedEdges` negative height standardized | `Sources/CheapshotPortable/OCR/Layout.swift:145` | `Tests/CheapshotPortableTests/LayoutTests.swift:647` |
| `storedEdges` NaN width keeps finite left edge | `Sources/CheapshotPortable/OCR/Layout.swift:143` | `Tests/CheapshotPortableTests/LayoutTests.swift:641` |
| `columns` empty input returns [] | `Sources/CheapshotPortable/OCR/Layout.swift:165` | `Tests/CheapshotPortableTests/LayoutTests.swift:90` |
| `columns` finite span is placed | `Sources/CheapshotPortable/OCR/Layout.swift:175` | `Tests/CheapshotPortableTests/LayoutTests.swift:80` |
| `columns` non-finite span is unplaced | `Sources/CheapshotPortable/OCR/Layout.swift:175` | `Tests/CheapshotPortableTests/LayoutTests.swift:554` |
| `columns` span group merges into the previous group | `Sources/CheapshotPortable/OCR/Layout.swift:181` | `Tests/CheapshotPortableTests/LayoutTests.swift:462` |
| `columns` span group starts a new group | `Sources/CheapshotPortable/OCR/Layout.swift:181` | `Tests/CheapshotPortableTests/LayoutTests.swift:447` |
| `columns` group at or above the column threshold | `Sources/CheapshotPortable/OCR/Layout.swift:188` | `Tests/CheapshotPortableTests/LayoutTests.swift:496` |
| `columns` group below the column threshold | `Sources/CheapshotPortable/OCR/Layout.swift:188` | `Tests/CheapshotPortableTests/LayoutTests.swift:504` |
| `columns` two or more columns | `Sources/CheapshotPortable/OCR/Layout.swift:189` | `Tests/CheapshotPortableTests/LayoutTests.swift:447` |
| `columns` fewer than two columns falls back to row order | `Sources/CheapshotPortable/OCR/Layout.swift:189` | `Tests/CheapshotPortableTests/LayoutTests.swift:470` |
| `columns` small group merges into the nearest column | `Sources/CheapshotPortable/OCR/Layout.swift:192` | `Tests/CheapshotPortableTests/LayoutTests.swift:534` |
| `columns` strictly closer column wins | `Sources/CheapshotPortable/OCR/Layout.swift:199` | `Tests/CheapshotPortableTests/LayoutTests.swift:534` |
| `columns` equidistant tie goes to the leftmost column | `Sources/CheapshotPortable/OCR/Layout.swift:199` | `Tests/CheapshotPortableTests/LayoutTests.swift:590` |
| `columns` unplaced lines ride with the last column | `Sources/CheapshotPortable/OCR/Layout.swift:203` | `Tests/CheapshotPortableTests/LayoutTests.swift:554` |
| `readingOrder` non-finite row parks at `Int.max` | `Sources/CheapshotPortable/OCR/Layout.swift:230` | `Tests/CheapshotPortableTests/LayoutTests.swift:252` |
| `readingOrder` finite row past `rowLimit` clamps high | `Sources/CheapshotPortable/OCR/Layout.swift:233` | `Tests/CheapshotPortableTests/LayoutTests.swift:266` |
| `readingOrder` finite row past `rowLimit` clamps low | `Sources/CheapshotPortable/OCR/Layout.swift:233` | `Tests/CheapshotPortableTests/LayoutTests.swift:266` |
| `readingOrder` non-finite left edge sorts last | `Sources/CheapshotPortable/OCR/Layout.swift:235` | `Tests/CheapshotPortableTests/LayoutTests.swift:580` |
| `readingOrder` row comparison | `Sources/CheapshotPortable/OCR/Layout.swift:241` | `Tests/CheapshotPortableTests/LayoutTests.swift:80` |
| `readingOrder` left-edge comparison | `Sources/CheapshotPortable/OCR/Layout.swift:243` | `Tests/CheapshotPortableTests/LayoutTests.swift:80` |
| `readingOrder` top tie-break (fuzz only, not pinned) | `Sources/CheapshotPortable/OCR/Layout.swift:244` | `Tests/CheapshotPortableTests/LayoutMainOracleTests.swift:129` |
| `median` odd count | `Sources/CheapshotPortable/OCR/Layout.swift:250` | `Tests/CheapshotPortableTests/LayoutPitchTests.swift:73` |
| `median` even count | `Sources/CheapshotPortable/OCR/Layout.swift:250` | `Tests/CheapshotPortableTests/LayoutPitchTests.swift:78` |
| `isTight` empty input is tight | `Sources/CheapshotPortable/OCR/Layout.swift:258` | `Tests/CheapshotPortableTests/LayoutPitchTests.swift:46` |
| `isTight` non-positive median is not tight | `Sources/CheapshotPortable/OCR/Layout.swift:260` | `Tests/CheapshotPortableTests/LayoutPitchTests.swift:62` |
| `isTight` within tolerance | `Sources/CheapshotPortable/OCR/Layout.swift:261` | `Tests/CheapshotPortableTests/LayoutPitchTests.swift:48` |
| `isTight` outside tolerance | `Sources/CheapshotPortable/OCR/Layout.swift:261` | `Tests/CheapshotPortableTests/LayoutPitchTests.swift:53` |
| `monospaceRuns` emit rejects under three voters | `Sources/CheapshotPortable/OCR/Layout.swift:298` | `Tests/CheapshotPortableTests/LayoutTests.swift:68` |
| `monospaceRuns` emit rejects empty voter slices | `Sources/CheapshotPortable/OCR/Layout.swift:298` | `Tests/CheapshotPortableTests/LayoutTests.swift:30` |
| `monospaceRuns` interior overrun splits the run | `Sources/CheapshotPortable/OCR/Layout.swift:311` | `Tests/CheapshotPortableTests/LayoutTests.swift:603` |
| `monospaceRuns` split recursion on both sides | `Sources/CheapshotPortable/OCR/Layout.swift:312` | `Tests/CheapshotPortableTests/LayoutTests.swift:603` |
| `monospaceRuns` trailing line inside the span extends the run | `Sources/CheapshotPortable/OCR/Layout.swift:317` | `Tests/CheapshotPortableTests/LayoutTests.swift:213` |
| `monospaceRuns` trailing line outside the span stops the run | `Sources/CheapshotPortable/OCR/Layout.swift:317` | `Tests/CheapshotPortableTests/LayoutTests.swift:200` |
| `monospaceRuns` tight voter extends the run | `Sources/CheapshotPortable/OCR/Layout.swift:327` | `Tests/CheapshotPortableTests/LayoutTests.swift:58` |
| `monospaceRuns` loose voter emits and restarts | `Sources/CheapshotPortable/OCR/Layout.swift:327` | `Tests/CheapshotPortableTests/LayoutTests.swift:30` |
| `monospaceRuns` first voter starts a run | `Sources/CheapshotPortable/OCR/Layout.swift:326` | `Tests/CheapshotPortableTests/LayoutTests.swift:58` |
| `render` detection path | `Sources/CheapshotPortable/OCR/Layout.swift:340` | `Tests/CheapshotPortableTests/LayoutTests.swift:23` |
| `render` explicit runs path | `Sources/CheapshotPortable/OCR/Layout.swift:347` | `Tests/CheapshotPortableTests/LayoutTests.swift:374` |
| `render` voter present sets cell and origin | `Sources/CheapshotPortable/OCR/Layout.swift:354` | `Tests/CheapshotPortableTests/LayoutTests.swift:374` |
| `render` no finite voter edge leaves no origin | `Sources/CheapshotPortable/OCR/Layout.swift:366` | `Tests/CheapshotPortableTests/LayoutTests.swift:351` |
| `render` NaN line origin indents at zero | `Sources/CheapshotPortable/OCR/Layout.swift:376` | `Tests/CheapshotPortableTests/LayoutTests.swift:316` |
| `render` indent clamps at `maxIndent` | `Sources/CheapshotPortable/OCR/Layout.swift:377` | `Tests/CheapshotPortableTests/LayoutTests.swift:84` |
| `render` negative cell count clamps to zero | `Sources/CheapshotPortable/OCR/Layout.swift:377` | `Tests/CheapshotPortableTests/LayoutTests.swift:226` |
| `text` joins rendered lines | `Sources/CheapshotPortable/OCR/Layout.swift:387` | `Tests/CheapshotPortableTests/LayoutTests.swift:27` |
| `textParts` opens a fence | `Sources/CheapshotPortable/OCR/Layout.swift:397` | `Tests/CheapshotPortableTests/LayoutTests.swift:27` |
| `textParts` closes a fence | `Sources/CheapshotPortable/OCR/Layout.swift:398` | `Tests/CheapshotPortableTests/LayoutTests.swift:200` |
| `textParts` closes an unterminated fence at the end | `Sources/CheapshotPortable/OCR/Layout.swift:401` | `Tests/CheapshotPortableTests/LayoutTests.swift:27` |
| `textParts` non-fenced line passes through | `Sources/CheapshotPortable/OCR/Layout.swift:399` | `Tests/CheapshotPortableTests/LayoutTests.swift:41` |

### ReadCoverage.swift

| Branch | Source | Reached by |
|---|---|---|
| `unread` drops an unusable probe box | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:28` | `Tests/CheapshotPortableTests/ReadCoverageTests.swift:148` |
| `unread` drops a null (disjoint) read intersection | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:31` | `Tests/CheapshotPortableTests/ReadCoverageTests.swift:106` |
| `unread` marks a box under `boxShare` unread | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:33` | `Tests/CheapshotPortableTests/ReadCoverageTests.swift:23` |
| `unread` marks a covered box read | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:33` | `Tests/CheapshotPortableTests/ReadCoverageTests.swift:30` |
| `isThin` nil probe is thin | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:44` | `Tests/CheapshotPortableTests/ReadCoverageTests.swift:119` |
| `isThin` under `minProbe` is not thin | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:46` | `Tests/CheapshotPortableTests/ReadCoverageTests.swift:117` |
| `isThin` at or over `minProbe` is decided | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:46` | `Tests/CheapshotPortableTests/ReadCoverageTests.swift:118` |
| `isThin` share below `minShare` is thin | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:48` | `Tests/CheapshotPortableTests/ReadCoverageTests.swift:116` |
| `isThin` share at `minShare` is not thin | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:48` | `Tests/CheapshotPortableTests/ReadCoverageTests.swift:115` |
| `usable` rejects a non-finite origin or size | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:53` | `Tests/CheapshotPortableTests/ReadCoverageTests.swift:137` |
| `usable` rejects zero width | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:55` | `Tests/CheapshotPortableTests/ReadCoverageTests.swift:139` |
| `usable` rejects zero height | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:55` | `Tests/CheapshotPortableTests/ReadCoverageTests.swift:139` |
| `usable` rejects an overflowing area | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:55` | `Tests/CheapshotPortableTests/ReadCoverageTests.swift:142` |
| `usable` standardizes a negative-size rect | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:54` | `Tests/CheapshotPortableTests/ReadCoverageTests.swift:151` |
| `unionArea` empty input returns 0 | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:63` | `Tests/CheapshotPortableTests/ReadCoverageTests.swift:23` |
| `unionArea` merges overlapping y spans | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:72` | `Tests/CheapshotPortableTests/ReadCoverageTests.swift:82` |
| `unionArea` starts a new span | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:72` | `Tests/CheapshotPortableTests/ReadCoverageTests.swift:87` |
| `unionArea` adds a closed span | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:73` | `Tests/CheapshotPortableTests/ReadCoverageTests.swift:82` |
| `unionArea` skips a slab with no spanning box | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:77` | `Tests/CheapshotPortableTests/ReadCoverageTests.swift:87` |
| `unionArea` adds the last open span | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:77` | `Tests/CheapshotPortableTests/ReadCoverageTests.swift:82` |

## Branches with no test

| Branch | Source | Why no test reaches it |
|---|---|---|
| `plan` guard fails on `bandHeight > overlap` | `Sources/CheapshotPortable/OCR/Bands.swift:34` | Every caller and test uses the default `bandHeight = height` (512), which is above `overlap` (192). No test passes a small `bandHeight`, so the public parameter's second refusal is unexercised. |
| `coveredShare` unusable probe box returns 1 | `Sources/CheapshotPortable/OCR/Bands.swift:195` | `merge` and the fuzz always pass finite, non-zero boxes. No test calls `coveredShare` with a NaN or zero-area box. |
| `coveredShare` unusable read box is skipped | `Sources/CheapshotPortable/OCR/Bands.swift:197` | Same: every whole-pass box in the tests is usable. |
| `cellWidth` measured value of zero or less falls through | `Sources/CheapshotPortable/OCR/Layout.swift:92` | No test constructs an `OCRLine` with `cellWidth: 0` or a negative value; every measured fixture is positive. |
| `rowPitch` `m > 0` false arm | `Sources/CheapshotPortable/OCR/Layout.swift:110` | Unreachable. Heights are filtered to `> 0` first, so a non-empty `heights` has a positive median. The arm is defensive only. |
| `edges` off-Apple arm (`storedEdges`) | `Sources/CheapshotPortable/OCR/Layout.swift:134` | Compile-time branch. On macOS the `#else` arm is not compiled into `edges`; `storedEdges` is tested directly (`Tests/CheapshotPortableTests/LayoutTests.swift:640`). The arm itself runs when `LayoutTests` and `LayoutPitchTests` run on the Windows CI job, a step marked `continue-on-error` (`.github/workflows/ci.yml:230`), so a failure there does not fail CI. |
| `columns` `hi >= lo` false arm | `Sources/CheapshotPortable/OCR/Layout.swift:175` | Unreachable. `edges` standardizes, so a finite `lo` and `hi` always satisfy `hi >= lo`; the clause guards against a future non-standardizing edge source. |
| `monospaceRuns` extension stops because the next line votes | `Sources/CheapshotPortable/OCR/Layout.swift:317` | Unreachable. Every voting line between a run's first voter and `limit` is in the emitted slice (the main loop at `Layout.swift:321` adds each voter or restarts at it, and a split passes the voters before it with `limit` set to the splitting non-voter), so no voter lies between `last.i` and `limit`: the loop always stops on `end < limit` or `inside`. The draft listed this as covered by `LayoutTests.swift:44`; it is not. |
| `readingOrder` `r.isNaN` arm | `Sources/CheapshotPortable/OCR/Layout.swift:232` | Unreachable. `rowPitch` returns 1 or a positive finite median (or infinity), and `y` is already finite, so `y / pitch` cannot be NaN. |
| `readingOrder` top tie-break outcome | `Sources/CheapshotPortable/OCR/Layout.swift:244` | Reached only by the seeded `LayoutMainOracleTests` fuzz (`Tests/CheapshotPortableTests/LayoutMainOracleTests.swift:129`). No deterministic test asserts two lines with the same quantized row and left edge but different tops. |
| `render` run bounds guard rejects an invalid range | `Sources/CheapshotPortable/OCR/Layout.swift:351` | No test passes a run outside `0..<s.count`; the guard is an internal-contract check. |
| `render` fallback to cell width when no line votes | `Sources/CheapshotPortable/OCR/Layout.swift:358` | No portable test hands `render(_:runs:)` a run whose lines all fail `vote`. The production path (`Sources/CheapshotCore/OCR/OCR.swift:199`) can reach it after an uncorrected second pass rewrites a run, but no deterministic portable fixture pins it; Vision-dependent core tests may hit it incidentally. |
| `render` continue when even the fallback finds no cell width | `Sources/CheapshotPortable/OCR/Layout.swift:359` | Same path as the fallback; needs a run whose lines have neither word-box evidence nor a usable width. |
| `render` `!cells.isNaN` false arm with finite edges | `Sources/CheapshotPortable/OCR/Layout.swift:376` | Reachable, no test. `cellWidth` is not strictly positive and finite: `bbox.width / n` rounds to 0 for a box of width `CGFloat.leastNonzeroMagnitude` (`Layout.swift:94`), giving `0 / 0`, and an infinite box width or measured cell gives `cell = .infinity`, so two finite edges whose difference overflows give `inf / inf`. The closest test (`Tests/CheapshotPortableTests/LayoutTests.swift:301`) overflows the edges with an 8 px cell, which yields infinity, not NaN. Same finding as item 9 of `test-gaps-tokens-layout.md`. |
| `usable` rejects a finite rect whose `maxX` or `maxY` overflows | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:55` | No test uses a rect with finite origin and finite size whose far edge overflows. The existing huge fixture (`Tests/CheapshotPortableTests/ReadCoverageTests.swift:142`) is caught earlier by the area check. |
| `unread` and `coveredShare` drop a zero-area (touching) intersection | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:31`, `Sources/CheapshotPortable/OCR/Bands.swift:199` | Every fixture either overlaps or is disjoint, and a disjoint pair exits on `i.isNull`, so a box that only shares an edge is never tried. Whether CoreGraphics returns null or a zero-width rect for a shared edge is platform behaviour, so a test should assert the outcome, not the arm (item 6 of `test-gaps-tokens-layout.md`). |
| `unionArea` `x1 > x0` false arm | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:66` | Unreachable. The x-edges come from a `Set`, sorted and deduped, so consecutive values are always strictly increasing. |

Additional note: `ReadCoverage.usableCount` (`Sources/CheapshotPortable/OCR/ReadCoverage.swift:39`)
has no direct test. It is used in production (`OCR.keep`, `Sources/CheapshotCore/OCR/OCR.swift:324`),
which `OCRRetryTests` exercises deterministically through the `OCR.checked` stub seam, no Vision call
(`Tests/CheapshotCoreTests/OCRRetryTests.swift:265-309`; the last of those tests probes 2 boxes, under
`minProbe`). Both arms of the `usableCount >= minProbe` test run there, but no test asserts the count itself.

## Follow-ups

1. Add a `BandsTests` case calling `plan(height: 1000, bandHeight: 192)` and
   `plan(height: 1000, bandHeight: 100)` to prove the second guard refuses a band height
   at or below `overlap`.
2. Add a `BandsTests` case merging with a NaN whole box and a NaN band box, so both
   `coveredShare` unusable arms (`Bands.swift:195`, `Bands.swift:197`) run.
3. Add a `LayoutTests` case with `cellWidth: 0` and `cellWidth: -1`, proving both fall
   back to the width-over-count estimate (`Layout.swift:92`).
4. Add a `LayoutTests` case passing `runs: [0..<10]` for a 3-line input, proving the
   bounds guard skips it without trapping (`Layout.swift:351`).
5. Add two `LayoutTests` cases for `render(_:runs:)`: a run of 20-character lines with
   `cellVariation: 0.2` (none votes, `cellWidth` does), which takes the fallback and stays
   fenced (`Layout.swift:358`); and a run of 3-character lines with zero-width boxes, which
   finds no cell and `continue`s, leaving them unfenced (`Layout.swift:359`).
6. Add a `ReadCoverageTests` case with a rect such as
   `CGRect(x: 1e308, y: 0, width: 1e308, height: 1e-300)`, where the area is finite but
   `maxX` overflows, proving `usable` rejects it (`ReadCoverage.swift:55`).
7. Add a deterministic `readingOrder` test with two lines on the same quantized row and
   the same left edge but different tops, pinning the `p.top < q.top` tie-break
   (`Layout.swift:244`) instead of leaving it to the fuzz.
8. Add a `LayoutTests` case rendering an explicit run of three `abcd` lines of width
   `CGFloat.leastNonzeroMagnitude`, so the cell is 0 and `!cells.isNaN` is false
   (`Layout.swift:376`): all three stay fenced at indent 0 without trapping.
9. Add a direct `ReadCoverage.usableCount` test over a mix of usable and degenerate
   boxes, so the production helper has its own assertion.
10. Add a `ReadCoverageTests` case with a read box that only touches the probe box
    (`(0, 0, 100, 10)` against `(100, 0, 50, 10)`), asserting the probe stays unread
    (`ReadCoverage.swift:31`).
11. Leave the five unreachable defensive arms (`Layout.swift:110`, `Layout.swift:175`,
    `Layout.swift:232`, `Layout.swift:317`, `ReadCoverage.swift:66`) without fixtures; a
    test would only pin today's arithmetic.
12. Many of these overlap `test-gaps-tokens-layout.md`; file one card per source area rather
    than one per doc, so the Layout and ReadCoverage tests are not written twice.
