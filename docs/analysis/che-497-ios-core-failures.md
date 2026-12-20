# CHE-497: why three ios-core tests fail on the iOS Simulator

Scope: the three failures the card lists for the ios-core job (failures 1 to 3). Diagnosis only:
this doc was written from the code at origin/main 93b990f1 with Read and git log; the Claude
review rebased it onto origin/main fce6e3da, and the push review updated the line numbers to
origin/main 5a5e694f (the only cited file that moved between the two is OCRBandingTests.swift). No Simulator,
xcodebuild or scripts/check-ios-core.sh run, and no Swift file changed. Failures 4 and 5 are the
OCRBandingTests pair and belong to CHE-393 (see "## Next").

TLDR: failure 1 is a timing test measuring microsecond scans on a shared Simulator, not a
superlinear rule; failure 2 is one per-image key that iOS ImageIO reports and the macOS-built
allowlist does not carry; failure 3 is the iOS Simulator's LaunchServices database not knowing
`.storyboard`, so the file is never typed as XML. Failures 1 and 3 change a test or add routes to the
text reader; failure 2 is fixed by stripping the key at the encoder, and only if that is not
possible by adding one value-pinned key to the metadata allowlist, which needs Ryan's approval.
None removes or relaxes a coverage check.

## Failure 1: OCRConfusableTests.testLookAlikeRuleIsLinear

Test and line: `Tests/CheapshotPortableTests/OCRConfusableTests.swift:123-140`, assertion at
`OCRConfusableTests.swift:138`. The card's failing unit is `.chp`, with a 4x input time ratio of
8.96 against the 8.0 limit.

Code path read: the test takes the look-alike GITHUB_PAT rule, `Rule.builtin.filter { $0.name ==
"GITHUB_PAT" }[1]` (`Sources/CheapshotPortable/Redaction/Rule.swift:275`), compiles its pattern
with `NSRegularExpression` (`OCRConfusableTests.swift:125`) and times `matches(in:range:)`
(`OCRConfusableTests.swift:130`) for each unit repeated 1,000 and 4,000 times. The rule's own
validator, `Validators.misreadGitHubBody` (`Sources/CheapshotPortable/Redaction/Validators.swift:328`),
is not called here; the test measures the regex alone.

The pattern is:

```
(?<![A-Za-z0-9_.\-+|/=~Ѐ-ӿ])[gaqcd9][hn][pousr](?:[ ]?_[ ]?|[ ]{1,2})?[A-Za-z0-9|+Ѐ-ӿ]{20,}(?=$|\s|[.,;:!?)\]}"'>]+(?:$|\s))
```

It has no nested quantifier over the input: a fixed-width negative lookbehind, three fixed-width
character classes, one optional separator group with two constant-width alternatives, one greedy
body class, and a trailing lookahead. (`Ѐ-ӿ` in the block is the Cyrillic block, U+0400 to U+04FF.) The
lookbehind class holds every character each of the
seven units in this test starts with (`/`, `+`, `|`, `=`, Cyrillic U+0430, `-`, `.`). So no match
can start at any `chp` in any unit: every candidate is rejected by the lookbehind in constant
time, and the engine only scans the string once. On the units this test builds, the rule has no
superlinear path. Off these units the rule stays linear too: the only backtracking is the greedy
body giving characters back to the trailing lookahead, O(run) once per start, and every start
inside a run is refused by the lookbehind (the body class is a subset of the lookbehind class).

The 8.96 is therefore most likely Simulator timing noise, not a superlinear rule. The test times
scans of 4 KB and 16 KB strings with `Date()` (wall clock) and keeps the fastest of 3. A scan of
that size is tens of microseconds, close to scheduler and clock noise on a shared Simulator, and
the macOS run of the same test passes. The `max(small, 1e-6)` floor does not help when both
measurements are real but noisy.

Evidence that would settle it:

1. Print the raw `small` and `large` times, not only the ratio, for each unit. If both are under
   about 1 ms, the ratio is noise-dominated.
2. Raise the sizes to 50,000 and 200,000 units and take the median of at least 5 runs. A linear
   scan gives a ratio near 4; a quadratic one gives about 16. If the ratio stays under 8 at the
   larger sizes, the 8.96 was noise.
3. Use a monotonic clock (`DispatchTime.now().uptimeNanoseconds` or `ContinuousClock`) instead of
   `Date()`, and repeat on an idle Simulator. A monotonic clock removes clock jumps, not scheduler
   preemption; thread CPU time (`clock_gettime(CLOCK_THREAD_CPUTIME_ID)`) removes both.
4. Compare the same measurement on macOS, where the test passes, and against a deliberately
   quadratic pattern as a control.

Proposed fix (test only): change `testLookAlikeRuleIsLinear` in
`Tests/CheapshotPortableTests/OCRConfusableTests.swift` to measure at sizes where the scan is well
above the noise floor (for example 50,000 and 200,000 units), time with a monotonic clock, and
take the median of several runs, keeping the 8.0 bound. If the larger sizes still show a ratio
above 8, file a separate card to find the costly unit with a profiler before touching the rule;
any rewrite (for example a linear scanner like `BearerTail`,
`Sources/CheapshotPortable/Redaction/BearerTail.swift`) must match every string the rule matches
today.

Strictness: this fix changes only the test. The rule pattern and the validator stay exactly as
they are, so redaction coverage is unchanged. If the regex is later replaced, it must keep
accepting every line `OCRConfusableTests.testMeasuredMisreadsAreRedacted`,
`testSeparatorVariants` and `testDoesNotCutOtherSecretsOrIdentifiers` accept today.

## Failure 2: ImageEncoderTests.testTightenedScrubbersAcceptImageIOLayouts

Test and line: `Tests/CheapshotCoreTests/ImageEncoderTests.swift:387-421`. The failure is thrown
inside `ImageEncoder.scrubAndCheck` at `Sources/CheapshotCore/Redact/ImageEncoder.swift:217` (the
unique/throw pair at `ImageEncoder.swift:216-217`), with the message "the encoded file failed the
metadata check: property".

Code path read: `scrubAndCheck` (`ImageEncoder.swift:168-219`) calls
`ImageMetadata.violations(in:format:width:height:)` at `ImageEncoder.swift:215`.
`violations` (`Sources/CheapshotCore/Redact/ImageMetadata.swift:71-110`) reads
`CGImageSourceCopyPropertiesAtIndex` and passes the per-image dictionary to
`propertyViolations` (`ImageMetadata.swift:116-139`). Any key outside `allowedTopLevel`
(`ImageMetadata.swift:27-31`) or outside an allowed dictionary's key list
(`ImageMetadata.swift:36-42`) is named by `kindForDictionary` (`ImageMetadata.swift:236-244`),
whose default arm returns the generic kind `"property"` (`ImageMetadata.swift:242`). The kind-only
message is by design: values never leave the file (rule 30), so the error names the kind, not the
key.

Which encode fails: two encodes in this test reach `scrubAndCheck`: the 1600x1200 noise JPEG
through `ImageEncoder.encode` (`ImageEncoderTests.swift:398`, which calls `scrubAndCheck` at
`ImageEncoder.swift:64`), and, only when the Simulator can write HEIC (`:406`), the JPEG written
from a HEIC-decoded image (`:410-418`). The file itself says some Simulators have no HEIC encoder
(`ImageEncoderTests.swift:8`), so the failure does not prove the HEIC path ran, and the kind-only
error does not say which encode threw. `testOutputPropertiesAreOnTheAllowlistInEveryFormat`
(`:437-448`) is not among the card's failures, so the 96x64 canvas output is presumably clean on
iOS; what differs is either the large size or the HEIC-decoded source image (only the image's own
attributes, such as its colour space, carry over through `CGImageDestinationAddImage`, not the
source file's properties).

Most likely reason iOS differs from macOS: the HEIC-decoded `CGImage`'s own attributes (such as its
colour space) reach the JPEG encoder, and the iOS ImageIO build reports one of them in
`CGImageSourceCopyPropertiesAtIndex` that macOS does not. The generic kind `"property"` means the
key is either a top-level key outside `allowedTopLevel` or an extra key inside `{JFIF}`, `{PNG}`, `{GIF}` or
`ContentLightLevelInfo`, or a top-level dictionary not on the list other than `{GPS}`, `{IPTC}`,
`{Exif}`, `{ExifAux}`, `{TIFF}` and `{Maker*}` (for PNG and JPEG, the only dictionaries whose extra keys do not map to a
more specific kind). One candidate is `NamedColorSpace` (`kCGImagePropertyNamedColorSpace`): ImageIO
already reports it for HEIC-backed images, which is why it is allowlisted inside HEIC's
`{FileContents}.Images` (`ImageMetadata.swift:49-51`), and `allowedTopLevel` does not carry it. The
alternative is an extra `{JFIF}` key. The kind-only error cannot settle which, so the first
diagnostic step is to print `Self.keySet(raw)` and `Self.keySet(try MetadataScrubJPEG.strip(raw))`
before the `scrubAndCheck` call on the Simulator, and the same for the 1600x1200 encode (`ImageEncoder.encode` throws a kind-only error and
returns no bytes, so call `ImageEncoder.rawEncode` (`ImageEncoder.swift:143`) on the same canvas
and print the key set of what it returns); the test already has `keySet` (`ImageEncoderTests.swift:221-239`), which prints the
top-level keys and each dictionary's keys.

First, let the diagnostic decide which path carries the key. Production never encodes the decoded
image as is: `ImageEncoder.encode` always redraws its input through `sRGBCanvas`
(`ImageEncoder.swift:61`) before `rawEncoder` and `scrubAndCheck` (`:63-64`). Only the test's HEIC
half skips that redraw: it builds a raw ImageIO JPEG straight from the decoded `CGImage`
(`ImageEncoderTests.swift:412`) and passes it to `scrubAndCheck` (`:418`).

- Key only on the HEIC-decoded raw path: a test-only change. Draw `decoded` onto the encoder's
  canvas (`ImageEncoder.sRGBCanvas`) before encoding, or keep the raw path and assert the layout
  properties it exists to check instead of the full allowlist. The scrubber and every allowlist
  stay as they are.
- Key on the 1600x1200 `ImageEncoder.encode` path: a production change, by the options below.

Proposed fix for the production case, in order of preference:

1. Strip the confirmed key at the encoder (the scrubber for that format), so the written file no
   longer carries it and the allowlist stays as it is. This is strictly stricter than today.
2. Only if the key cannot be stripped (a property ImageIO derives rather than one stored in the
   file): add it to `allowedTopLevel` (`ImageMetadata.swift:27`) with its value pinned to one
   constant in the switch at `ImageMetadata.swift:119-127` (for `NamedColorSpace`, the canvas's
   sRGB name, the same equality idea as `ProfileName` at `:122`; a boolean such as `IsFloat` or
   `IsIndexed` pinned to `false`), the way `Headroom` was added (`ImageMetadata.swift:13,30,125`).
   If the confirmed key is an extra key inside a dictionary such as `{JFIF}`, the list to change is
   that dictionary's entry in `allowedDictionaries` (`ImageMetadata.swift:36-42`), not
   `allowedTopLevel`, with the same value pin and the same approval.
   If it carries free-form text, it must be stripped, never allowed.

Strictness: option 1 keeps every allowlist as it is. Option 2 is a deliberate allowlist addition
and needs Ryan's approval under this card's no-loosening rule before it is built: its value is
pinned to one constant, so a file can carry no information through it, and any other value fails
closed, but it is still one more key on the list. No existing entry in `allowedTopLevel` or in
any dictionary allowlist is removed or widened either way. This is the deliberate path the file's
own comment describes (`ImageMetadata.swift:11-15`): a new OS key fails closed, shows up in the
test, and is handled on purpose, never by default.

## Failure 3: MarkupTextLeakTests.testXMLFamilyTypeIsDecodedToo

Test and line: `Tests/CheapshotCoreTests/MarkupTextLeakTests.swift:111-114`, which writes
`Main.storyboard` and calls the `read` helper (`MarkupTextLeakTests.swift:35-43`) and
`Pipeline.read`. The card's stack frame cites `Sources/CheapshotCore/Pipeline/Pipeline.swift:716`
for the thrown "unknown file type". In this tree that statement is
`throw ReadError.unknownType` at `Pipeline.swift:883`; later commits moved it down the file (it
was at `Pipeline.swift:574` in 2f6689c1, the commit that added it), so 716 is the card's run-time
line, not this tree's.

Code path read: `Pipeline.kind(ofPath:)` (`Pipeline.swift:774-781`) types the name from
`UTType(filenameExtension:)` at `Pipeline.swift:776`. `Pipeline.markupFormat(ofPath:)`
(`Pipeline.swift:804-811`) calls `markupFormat(ofName:)` (`Pipeline.swift:830-836`), which also
uses `UTType(filenameExtension:)` at `Pipeline.swift:832` and returns `.markup` only when the type
conforms to `.html` or `.xml`. `Pipeline.read(path:)` (`Pipeline.swift:856-885`) sends a `.text`
name to `readTextFile` (`Pipeline.swift:898-918`), and sends a nil kind to the image decoder; when
that decoder fails, it throws `ReadError.unknownType` at `Pipeline.swift:883`.

Most likely reason iOS differs from macOS: both the file lane's routing and the markup decode
depend on the system's content-type database. On macOS, `.storyboard` resolves to
`com.apple.interfacebuilder.storyboard`, declared by Xcode and conforming to `public.xml`, so
`kind` is `.text` and `markupFormat` is `.markup` (the test's own comment says this at
`MarkupTextLeakTests.swift:112`). The iOS Simulator runtime's LaunchServices database does not
carry Xcode's Interface Builder declarations. There, `UTType(filenameExtension: "storyboard")`
returns nil or a dynamic type that conforms only to `public.data`, not `public.xml`. The name is
therefore not typed as text or XML, `read(path:)` sends it to the image decoder, that decoder
cannot open the XML text, and the read throws `unknownType`. This is a type-database difference,
not a markup decoder bug: the decoder would handle the file if it were reached.

Proposed fix: add a fixed XML-family extension set to `Pipeline` (for example
`xmlFamilyExtensions`) and consult it in `Pipeline.markupFormat(ofName:)`
(`Pipeline.swift:830-836`) and in `Pipeline.kind(ofPath:)` (`Pipeline.swift:774-781`), each with its
own condition: `kind` uses the set only when the `UTType` lookup yields no kind (nil, or a type that
is not PDF, image or text), and `markupFormat` uses it whenever the type conforms to neither `.html`
nor `.xml` (so a set member the database types as plain text still gets the markup view). Both
functions already lowercase the extension (`Pipeline.swift:775`, `:831`). The set should hold the extensions macOS types as `public.xml` or text but the
iOS database may not know: at least `storyboard` and `xib`, plus `xml`, `xsd`, `xsl`, `xslt`,
`rss` and `atom`. Keep `UTType` as the first choice; the set only adds names. `kind` returns
`.text` for a set member, and `markupFormat` returns `.markup`.

Strictness: routing more names to the text reader only adds markup decode views to redact; the
source pass still runs (`Pipeline.readText`, `Pipeline.swift:285-298`), so redaction can only
widen. A set member whose bytes are not text still falls back to the image decoder in
`read(path:)` (`Pipeline.swift:872-876`), as today, and a file that the system already types
correctly is unaffected. One exception: that
fallback catches only `ReadError.unreadableText` (`Pipeline.swift:873`). A set member over
`textFileLimit` (50 MB) throws `ReadError.textTooLarge` before any decode
(`Pipeline.swift:909-915`), and nothing catches it, so a renamed image over 50 MB is refused, not
decoded as an image. Today a name with no type, or a type that is not PDF, image or text (an extensionless or
unknown name), reaches the image decoder at that size, so the new set turns that into a refusal
for the added names. No coverage check is removed. Do not add `svg` to this set unless that
route change is intended: on macOS SVG conforms to `public.image` and reads through the image
lane, so adding it to the text set would move it to the text reader.

## Next

Follow-up cards to file, in this order:

1. Failure 1 card: make `testLookAlikeRuleIsLinear` noise-proof (larger sizes, monotonic clock,
   median) and settle linearity there. Test-only, rule unchanged. File:
   `Tests/CheapshotPortableTests/OCRConfusableTests.swift`.
2. Failure 2 card: print the key sets for both JPEG encodes on the Simulator. If the key is only
   on the HEIC-decoded raw path, fix the test (redraw onto the sRGB canvas) and touch no scrubber or
   allowlist. If the 1600x1200 `encode` path carries it, strip the confirmed key at the encoder; a
   value-pinned `allowedTopLevel` (or per-dictionary) entry only
   with Ryan's approval. Files: `Tests/CheapshotCoreTests/ImageEncoderTests.swift`,
   `Sources/CheapshotCore/Redact/ImageEncoder.swift` and the format's scrubber (option 1),
   `Sources/CheapshotCore/Redact/ImageMetadata.swift` (option 2).
3. Failure 3 card: add the XML-family extension set in `Pipeline.markupFormat(ofName:)` and
   `Pipeline.kind(ofPath:)`. File: `Sources/CheapshotCore/Pipeline/Pipeline.swift`.
   Proposed routing tests, next to `MarkupTextLeakTests.testXMLFamilyTypeIsDecodedToo`: each set
   member routes to `.text` with the markup view; a set member holding image bytes still falls back to
   the image decoder; and an oversized case, a set-member name (such as `.storyboard`) holding more
   than `textFileLimit` bytes, expects `ReadError.textTooLarge` and no image decode.
4. Failures 4 and 5 are already tracked by CHE-393 and are not fixed here:
   `OCRBandingTests.testPage1440x9640` (`Tests/CheapshotCoreTests/OCRBandingTests.swift:232`) and
   `OCRBandingTests.testMaskPage1440x9640` (`Tests/CheapshotCoreTests/OCRBandingTests.swift:338`),
   both on `BandingFixtures.specs[2]`. CHE-393 (PR #386) skips both on the iOS Simulator with
   `XCTSkip` (`OCRBandingTests.simulatorSkips`); macOS still runs them on every PR. They are
   skipped there, not fixed, and the 1440x9640 page is not verified on iOS.
5. Done when a scheduled or dispatched ios-core run passes failures 1 to 3 and skips 4 and 5.
   Until then the daily run stays red, as the workflow says (`.github/workflows/ios-core.yml:9-11`).
