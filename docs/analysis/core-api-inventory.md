# CheapshotCore public API inventory (CHE-581)

Advisory, read-only inventory of the public surface declared in `Sources/CheapshotCore`. Built at origin/main 6f0ac742; reviewed against the current tree origin/main e5a2ec19, where `OCR/OCR.swift` lines moved (the OCR rows below are corrected to e5a2ec19). No source file was changed.

## Summary

`Sources/CheapshotCore/Exports.swift` is three lines. Line 3 is `@_exported import CheapshotPortable`, so `import CheapshotCore` re-exports the whole `CheapshotPortable` public surface (Redactor, Rule, Layout, Tokens, Ledger, OCR line types and the rest). The inventory below covers only the declarations written in `Sources/CheapshotCore` itself; the re-exported Portable surface is a separate module and is out of scope here.

The public surface spans 17 of the 23 Swift files under `Sources/CheapshotCore`; the other six (`Exports.swift`, `OCR/VisionGate.swift`, `PDF/PDFLayerBoxes.swift`, `Redact/ImageMetadata.swift`, `Redact/RedactOCR.swift`, `Redact/Verify.swift`) declare nothing public. It falls into seven areas: clipboard access, masking, OCR and image loading, PDF reading, the read pipeline, image and PDF redaction, and video transcription. The `Redact` namespace is split across three files (`Publish.swift`, `Redact.swift`, `RedactPDF.swift`), so an API reader has to assemble it from three places.

Two public types are macOS-only because their declarations are wrapped in `#if os(macOS)` (`Sources/CheapshotCore/Clipboard/Clipboard.swift:58`, `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:3`): `PasteboardClipboard` (AppKit) and `FFmpegFrameSource` (child process). The rest build on iOS as well, which is why several files say so in their header comments.

Grep over `Tests/` finds no reference in test code for 19 public symbols (comments, test-method names and assertion messages do not count; six of the 19 are named only in those). Most are exercised indirectly through a caller (for example `PDFSource.Failure` is thrown by `PDFSource.pages` and caught by tests, but the type name never appears), so the gap is naming and not behaviour. They are listed in the next-to-last section.

## Public symbols

One row per public type or function. Locations are `file:line` for the declaration. Stored properties and plain memberwise initialisers are not listed; initialisers with defaults or side effects are.

### BuildInfo and version

| Symbol | Kind | Location | Purpose |
|---|---|---|---|
| `cheapshotBuild` | constant | `Sources/CheapshotCore/BuildInfo.swift:3` | Build stamp appended to the version string; empty in a plain build. |
| `cheapshotBaseVersion` | constant | `Sources/CheapshotCore/Version.swift:8` | Base semantic version, currently 0.6.6. |
| `cheapshotVersion` | constant | `Sources/CheapshotCore/Version.swift:9` | Version string with the build stamp appended when one exists. |

### Clipboard

| Symbol | Kind | Location | Purpose |
|---|---|---|---|
| `ClipboardPayload` | enum | `Sources/CheapshotCore/Clipboard/Clipboard.swift:13` | The one item `replace(with:)` writes: redacted text or a masked PNG. |
| `ClipboardSource` | protocol | `Sources/CheapshotCore/Clipboard/Clipboard.swift:21` | Clipboard seam: change count, image bytes, file URLs, file item count and replace. |
| `ClipboardSource.holdsFileItems` | property | `Sources/CheapshotCore/Clipboard/Clipboard.swift:48` | True when any clipboard item carries a file URL. |
| `ClipboardSource.readFileURL` | function | `Sources/CheapshotCore/Clipboard/Clipboard.swift:52` | The single copied file URL, or nil when there are none or more than one. |
| `PasteboardClipboard` | class | `Sources/CheapshotCore/Clipboard/Clipboard.swift:61` | `ClipboardSource` over `NSPasteboard`, general pasteboard by default; macOS only. |
| `PasteboardClipboard.init` | function | `Sources/CheapshotCore/Clipboard/Clipboard.swift:64` | Builds the adapter over a given pasteboard. |
| `PasteboardClipboard.imageTypes` | constant | `Sources/CheapshotCore/Clipboard/Clipboard.swift:68` | Image pasteboard types read, most preferred first. |
| `PasteboardClipboard.readImage` | function | `Sources/CheapshotCore/Clipboard/Clipboard.swift:74` | Reads image bytes, and returns nil whenever file URLs are present. |
| `PasteboardClipboard.readFileURLs` | function | `Sources/CheapshotCore/Clipboard/Clipboard.swift:88` | Reads copied file URLs, resolving Finder reference URLs. |
| `PasteboardClipboard.replace` | function | `Sources/CheapshotCore/Clipboard/Clipboard.swift:102` | Clears the pasteboard and writes one payload item. |

### Mask

| Symbol | Kind | Location | Purpose |
|---|---|---|---|
| `MaskReason` | enum | `Sources/CheapshotCore/Mask/Masker.swift:13` | Why a box was painted: a rule changed the line or Vision was unsure. |
| `MaskBox` | struct | `Sources/CheapshotCore/Mask/Masker.swift:18` | A painted rectangle and its reason. |
| `MaskResult` | struct | `Sources/CheapshotCore/Mask/Masker.swift:25` | Masked image, boxes, redaction report and round count. |
| `Masker` | enum | `Sources/CheapshotCore/Mask/Masker.swift:34` | Namespace for the mask lane. |
| `Masker.Failure` | struct | `Sources/CheapshotCore/Mask/Masker.swift:35` | Mask failure with a message and a `Kind`. |
| `Masker.Failure.Kind` | enum | `Sources/CheapshotCore/Mask/Masker.swift:37` | Whether a retry may help (`unconfirmed`) or will not (`error`). |
| `Masker.maxRounds` | constant | `Sources/CheapshotCore/Mask/Masker.swift:53` | Round cap for mask, re-read and mask again. |
| `Masker.strippedPNG` | function | `Sources/CheapshotCore/Mask/Masker.swift:61` | Upright PNG bytes with no metadata, plus size and frame count. |
| `Masker.findBoxes` | function | `Sources/CheapshotCore/Mask/Masker.swift:121` | Union of risky boxes from three OCR passes. |
| `Masker.Scan` | struct | `Sources/CheapshotCore/Mask/Masker.swift:135` | Boxes plus the highest line count seen by any pass. |
| `Masker.scan` | function | `Sources/CheapshotCore/Mask/Masker.swift:149` | Same passes as `findBoxes` with a line count and an optional floor read. |
| `Masker.pad` | function | `Sources/CheapshotCore/Mask/Masker.swift:700` | Padding added around a box before painting. |
| `Masker.painted` | function | `Sources/CheapshotCore/Mask/Masker.swift:703` | Painted rectangle clipped to the image bounds. |
| `Masker.paint` | function | `Sources/CheapshotCore/Mask/Masker.swift:710` | Draws black boxes onto a fresh canvas. |
| `Masker.mask` | function | `Sources/CheapshotCore/Mask/Masker.swift:993` | Full mask loop: paint, re-read, repaint until clean or refused. |
| `Masker.pngData` | function | `Sources/CheapshotCore/Mask/Masker.swift:1117` | PNG bytes for a `CGImage`. |

### OCR and image loading

| Symbol | Kind | Location | Purpose |
|---|---|---|---|
| `OCR` | enum | `Sources/CheapshotCore/OCR/OCR.swift:5` | Namespace for Vision OCR reads. |
| `OCR.minimumWordChars` | constant | `Sources/CheapshotCore/OCR/OCR.swift:8` | Minimum word length used by word-cell geometry. |
| `OCR.Failure` | struct | `Sources/CheapshotCore/OCR/OCR.swift:10` | OCR failure with timeout and out-of-budget flags. |
| `OCR.recognize` | function | `Sources/CheapshotCore/OCR/OCR.swift:85` | Vision text recognition on one image, banded by default. |
| `OCR.recognizeLayout` | function | `Sources/CheapshotCore/OCR/OCR.swift:158` | Vision recognition returned as layout lines. |
| `OCR.Status` | enum | `Sources/CheapshotCore/OCR/OCR.swift:222` | Read status: `ok` or `empty`. |
| `OCR.CheckedLayout` | struct | `Sources/CheapshotCore/OCR/OCR.swift:229` | Checked layout lines plus retry, screenshot-like and thin flags. |
| `OCR.recognizeLayoutChecked` | function | `Sources/CheapshotCore/OCR/OCR.swift:268` | Checked layout read with cold-start retry and thin check. |
| `OCR.isScreenshotLike` | function | `Sources/CheapshotCore/OCR/OCR.swift:396` | Heuristic for whether an image looks like a screenshot. |
| `WarmUp` | enum | `Sources/CheapshotCore/OCR/WarmUp.swift:13` | Warms Vision on a built-in image. |
| `WarmUp.run` | function | `Sources/CheapshotCore/OCR/WarmUp.swift:26` | Runs the checked read over the built-in image and throws when Vision fails. |
| `ImageLoader` | enum | `Sources/CheapshotCore/OCR/ImageLoader.swift:13` | Turns image files or bytes into upright `CGImage`s. |
| `ImageLoader.load(path:)` | function | `Sources/CheapshotCore/OCR/ImageLoader.swift:15` | Upright `CGImage` from a file path, with the AppKit fallback on macOS. |
| `ImageLoader.load(data:)` | function | `Sources/CheapshotCore/OCR/ImageLoader.swift:21` | Upright `CGImage` from image bytes. |
| `ImageLoader.pixelSize(path:)` | function | `Sources/CheapshotCore/OCR/ImageLoader.swift:27` | Oriented pixel size of a file. |
| `ImageLoader.decodeFile` | function | `Sources/CheapshotCore/OCR/ImageLoader.swift:37` | ImageIO decode plus frame count, with no AppKit fallback. |
| `ImageLoader.pixelSize(data:)` | function | `Sources/CheapshotCore/OCR/ImageLoader.swift:43` | Oriented pixel size of image bytes. |

### PDF reading

| Symbol | Kind | Location | Purpose |
|---|---|---|---|
| `PDFLane` | enum | `Sources/CheapshotCore/PDF/PDFSource.swift:12` | Page lane: text layer or scan. |
| `PDFPageResult` | struct | `Sources/CheapshotCore/PDF/PDFSource.swift:14` | One page's lane, lines, rendered size and OCR status. |
| `PDFDocumentResult` | struct | `Sources/CheapshotCore/PDF/PDFSource.swift:32` | Document path, hash, page count and pages. |
| `PDFSource` | enum | `Sources/CheapshotCore/PDF/PDFSource.swift:50` | Two-lane PDF text extraction. |
| `PDFSource.Failure` | struct | `Sources/CheapshotCore/PDF/PDFSource.swift:51` | PDF read failure with a message. |
| `PDFSource.scanLaneThreshold` | constant | `Sources/CheapshotCore/PDF/PDFSource.swift:56` | Non-whitespace layer character floor for the text lane. |
| `PDFSource.renderScale` | constant | `Sources/CheapshotCore/PDF/PDFSource.swift:57` | Render scale for OCR pages (2x). |
| `PDFSource.minimumLinePairs` | constant | `Sources/CheapshotCore/PDF/PDFSource.swift:60` | Minimum word pairs before an OCR line is judged against the layer. |
| `PDFSource.missingLineShare` | constant | `Sources/CheapshotCore/PDF/PDFSource.swift:66` | Share of missing word pairs that marks a layer miss. |
| `PDFSource.sha256(of:)` | function | `Sources/CheapshotCore/PDF/PDFSource.swift:68` | SHA-256 of a PDF file, lowercase hex. |
| `PDFSource.pages` | function | `Sources/CheapshotCore/PDF/PDFSource.swift:74` | Reads pages through the text or scan lane. |
| `PDFSource.text` | function | `Sources/CheapshotCore/PDF/PDFSource.swift:110` | Plain text with page separators. |

### Read pipeline

| Symbol | Kind | Location | Purpose |
|---|---|---|---|
| `Pipeline` | enum | `Sources/CheapshotCore/Pipeline/Pipeline.swift:13` | Read pipeline namespace shared by the CLI and the app. |
| `Pipeline.RulesSource` | struct | `Sources/CheapshotCore/Pipeline/Pipeline.swift:18` | Rules file URL and whether it was named explicitly. |
| `Pipeline.rulesSource` | function | `Sources/CheapshotCore/Pipeline/Pipeline.swift:28` | Picks the rules file from an explicit path, the environment or the ledger folder. |
| `Pipeline.redactor` | function | `Sources/CheapshotCore/Pipeline/Pipeline.swift:45` | Builds a redactor from built-in plus custom rules. |
| `Pipeline.ruleSelection` | function | `Sources/CheapshotCore/Pipeline/Pipeline.swift:58` | Resolves a preset and toggle policy into a rule selection. |
| `Pipeline.Redaction` | enum | `Sources/CheapshotCore/Pipeline/Pipeline.swift:80` | Redact with a redactor or leave raw, said out loud. |
| `Pipeline.redact` | function | `Sources/CheapshotCore/Pipeline/Pipeline.swift:93` | Redacts text or returns it unchanged for `.raw`. |
| `Pipeline.withheldLineText` | constant | `Sources/CheapshotCore/Pipeline/Pipeline.swift:101` | Placeholder for a line whose page cannot be split back into lines. |
| `Pipeline.TextRead` | struct | `Sources/CheapshotCore/Pipeline/Pipeline.swift:259` | Redacted text, report, token count and redaction flag. |
| `Pipeline.readText` | function | `Sources/CheapshotCore/Pipeline/Pipeline.swift:275` | Redacts a raw text string. |
| `Pipeline.ReadError` | enum | `Sources/CheapshotCore/Pipeline/Pipeline.swift:288` | Read failures such as a text file over the limit. |
| `Pipeline.ImageRead` | struct | `Sources/CheapshotCore/Pipeline/Pipeline.swift:320` | Image text, report, lines, sizes and token counts. |
| `Pipeline.readImage(path:)` | function | `Sources/CheapshotCore/Pipeline/Pipeline.swift:355` | Reads an image file into redacted text. |
| `Pipeline.readImage(data:)` | function | `Sources/CheapshotCore/Pipeline/Pipeline.swift:361` | Reads image bytes into redacted text. |
| `Pipeline.readImage(_:)` | function | `Sources/CheapshotCore/Pipeline/Pipeline.swift:368` | Reads a `CGImage` into redacted text. |
| `Pipeline.PDFRead` | struct | `Sources/CheapshotCore/Pipeline/Pipeline.swift:601` | PDF document, text, report and token counts. |
| `Pipeline.readPDF` | function | `Sources/CheapshotCore/Pipeline/Pipeline.swift:620` | Reads a PDF into redacted text. |
| `Pipeline.InputKind` | enum | `Sources/CheapshotCore/Pipeline/Pipeline.swift:643` | Input kinds: image, PDF or text. |
| `Pipeline.kind` | function | `Sources/CheapshotCore/Pipeline/Pipeline.swift:652` | Classifies a path by its resolved type. |
| `Pipeline.markupFormat` | function | `Sources/CheapshotCore/Pipeline/Pipeline.swift:682` | Detects a markup text format from the path. |
| `Pipeline.ReadResult` | enum | `Sources/CheapshotCore/Pipeline/Pipeline.swift:717` | Result of a path read: text, image or PDF. |
| `Pipeline.read` | function | `Sources/CheapshotCore/Pipeline/Pipeline.swift:734` | Reads any supported path into the matching result. |
| `Pipeline.textFileLimit` | constant | `Sources/CheapshotCore/Pipeline/Pipeline.swift:767` | Text file size limit, 50 MB. |
| `Pipeline.readTextFile` | function | `Sources/CheapshotCore/Pipeline/Pipeline.swift:775` | Reads and redacts a text file. |
| `Pipeline.decodeText` | function | `Sources/CheapshotCore/Pipeline/Pipeline.swift:804` | Decodes text bytes with a BOM-aware decoder. |
| `Pipeline.Totals` | struct | `Sources/CheapshotCore/Pipeline/Pipeline.swift:838` | Ledger totals accumulator. |
| `Pipeline.Totals.add` | function | `Sources/CheapshotCore/Pipeline/Pipeline.swift:843` | Adds one input's image tokens, text tokens and redactions to the totals. |
| `Pipeline.ledgerEntries` | function | `Sources/CheapshotCore/Pipeline/Pipeline.swift:850` | Ledger entries for PDF and image totals. |
| `Pipeline.ledgerEntry` | function | `Sources/CheapshotCore/Pipeline/Pipeline.swift:858` | One ledger entry with its redaction flag. |
| `Pipeline.savings` | function | `Sources/CheapshotCore/Pipeline/Pipeline.swift:866` | Token savings and percentage. |

### Image encoding and the JPEG exit

| Symbol | Kind | Location | Purpose |
|---|---|---|---|
| `ImageEncoder` | enum | `Sources/CheapshotCore/Redact/ImageEncoder.swift:38` | Checked image encoding in the six formats the engine writes. |
| `ImageEncoder.Failure` | enum | `Sources/CheapshotCore/Redact/ImageEncoder.swift:39` | Encoder failure: unsupported format, encode failure or metadata check. |
| `ImageEncoder.encode` | function | `Sources/CheapshotCore/Redact/ImageEncoder.swift:59` | Pixels in, scrubbed and checked bytes out. |
| `JPEGExit` | enum | `Sources/CheapshotCore/Redact/JPEGExit.swift:26` | JPEG exit that writes only its own encode of the approved canvas. |
| `JPEGExit.Refusal` | struct | `Sources/CheapshotCore/Redact/JPEGExit.swift:30` | Why the JPEG exit refused, by kind. |
| `JPEGExit.sealed` | function | `Sources/CheapshotCore/Redact/JPEGExit.swift:50` | Returns the exit's own JPEG bytes or refuses. |

### Redaction: publish, image and PDF

| Symbol | Kind | Location | Purpose |
|---|---|---|---|
| `Redact` | enum | `Sources/CheapshotCore/Redact/Publish.swift:47` | Redact engine namespace. |
| `Redact.PublishError` | enum | `Sources/CheapshotCore/Redact/Publish.swift:51` | Why publish wrote nothing under the final name. |
| `Redact.Published` | struct | `Sources/CheapshotCore/Redact/Publish.swift:76` | Published file URL, byte count and SHA-256. |
| `Redact.publish` | function | `Sources/CheapshotCore/Redact/Publish.swift:122` | Writes bytes under a final name without replacing anything. |
| `Redact.OutputFormat` | enum | `Sources/CheapshotCore/Redact/Redact.swift:48` | Output container: the source type or a fixed format. |
| `Redact.Options` | struct | `Sources/CheapshotCore/Redact/Redact.swift:55` | Image redaction options. |
| `Redact.Failure` | enum | `Sources/CheapshotCore/Redact/Redact.swift:71` | Image redaction failure with a reason code. |
| `Redact.Image` | struct | `Sources/CheapshotCore/Redact/Redact.swift:109` | A written redacted image with its report. |
| `Redact.Refusal` | struct | `Sources/CheapshotCore/Redact/Redact.swift:144` | Why nothing was written, plus OCR facts. |
| `Redact.Result` | enum | `Sources/CheapshotCore/Redact/Redact.swift:151` | Written image or refusal. |
| `Redact.maxInputBytes` | constant | `Sources/CheapshotCore/Redact/Redact.swift:155` | Input byte cap, 256 MB. |
| `Redact.maxPixels` | constant | `Sources/CheapshotCore/Redact/Redact.swift:156` | Pixel cap, 120 megapixels. |
| `Redact.maxRounds` | constant | `Sources/CheapshotCore/Redact/Redact.swift:158` | Paint, encode and verify round cap. |
| `Redact.image(data:)` | function | `Sources/CheapshotCore/Redact/Redact.swift:203` | Redacts image bytes. |
| `Redact.image(url:)` | function | `Sources/CheapshotCore/Redact/Redact.swift:208` | Redacts an image file. |
| `Redact.PDFOptions` | struct | `Sources/CheapshotCore/Redact/RedactPDF.swift:33` | PDF redaction options. |
| `Redact.PDFOptions.dpiRange` | constant | `Sources/CheapshotCore/Redact/RedactPDF.swift:47` | Allowed DPI range, 36 to 600. |
| `Redact.PDFFailure` | enum | `Sources/CheapshotCore/Redact/RedactPDF.swift:53` | PDF redaction failure with a reason code. |
| `Redact.PDFPageReport` | struct | `Sources/CheapshotCore/Redact/RedactPDF.swift:108` | One written page's counts and reasons. |
| `Redact.PDFCopy` | struct | `Sources/CheapshotCore/Redact/RedactPDF.swift:122` | A written flattened PDF. |
| `Redact.PDFRefusal` | struct | `Sources/CheapshotCore/Redact/RedactPDF.swift:139` | First page that could not be cleared. |
| `Redact.PDFResult` | enum | `Sources/CheapshotCore/Redact/RedactPDF.swift:145` | Written PDF copy or refusal. |
| `Redact.pdf(data:)` | function | `Sources/CheapshotCore/Redact/RedactPDF.swift:162` | Redacts PDF bytes into a flattened copy. |
| `Redact.pdf(url:)` | function | `Sources/CheapshotCore/Redact/RedactPDF.swift:168` | Redacts a PDF file into a flattened copy. |

### Video

| Symbol | Kind | Location | Purpose |
|---|---|---|---|
| `VideoFrame` | struct | `Sources/CheapshotCore/Video/FrameSource.swift:4` | A frame image and its time. |
| `FrameSource` | protocol | `Sources/CheapshotCore/Video/FrameSource.swift:12` | Yields video frames for the transcriber. |
| `VideoSegment` | struct | `Sources/CheapshotCore/Video/VideoTranscriber.swift:4` | A transcript segment with time and text. |
| `VideoTranscript` | struct | `Sources/CheapshotCore/Video/VideoTranscriber.swift:10` | Segments, frame counts, token count and redaction report. |
| `VideoTranscriber` | struct | `Sources/CheapshotCore/Video/VideoTranscriber.swift:22` | Frames to OCR to redaction to deduped timestamped segments. |
| `VideoTranscriber.OCRFunction` | typealias | `Sources/CheapshotCore/Video/VideoTranscriber.swift:23` | The OCR seam the transcriber calls. |
| `VideoTranscriber.Failure` | struct | `Sources/CheapshotCore/Video/VideoTranscriber.swift:25` | Transcriber failure with a message. |
| `VideoTranscriber.init` | function | `Sources/CheapshotCore/Video/VideoTranscriber.swift:36` | Builds the transcriber over a frame source, with default dedupe threshold, confidence floor, redactor and OCR seam. |
| `VideoTranscriber.transcribe` | function | `Sources/CheapshotCore/Video/VideoTranscriber.swift:41` | Transcribes a video into timestamped segments. |
| `VideoTranscriber.similarity` | function | `Sources/CheapshotCore/Video/VideoTranscriber.swift:77` | Token-set overlap used to drop duplicate screens. |
| `VideoTranscriber.stamp` | function | `Sources/CheapshotCore/Video/VideoTranscriber.swift:87` | Formats a time as `mm:ss`. |
| `FFmpegFrameSource` | struct | `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:11` | ffmpeg-backed frame source for the CLI; macOS only. |
| `FFmpegFrameSource.Failure` | struct | `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:12` | Frame source failure with a message. |
| `FFmpegFrameSource.init` | function | `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:57` | Builds the source with optional path, threshold, times and warning sink. |
| `FFmpegFrameSource.defaultTempBase` | function | `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:71` | Default temp folder for extracted frames. |
| `FFmpegFrameSource.standardErrorWarning` | function | `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:77` | Default warning sink writing to stderr. |
| `FFmpegFrameSource.findFFmpeg` | function | `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:82` | Finds an ffmpeg binary on PATH or in the usual install locations. |
| `FFmpegFrameSource.filterChain` | function | `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:95` | ffmpeg filter chain for scene detection. |
| `FFmpegFrameSource.frames` | function | `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:99` | Streams extracted frames as `CGImage`s. |

## Public symbols with no test reference

These symbols have no reference in test code under `Tests/` (grep for the name, including the qualified form; a mention in a comment, a test-method name or an assertion message does not count, and is noted where it exists). Several are still exercised indirectly through a caller, as noted.

| Symbol | Location | Note |
|---|---|---|
| `MaskReason` | `Sources/CheapshotCore/Mask/Masker.swift:13` | No test names the type; tests pass `.redacted` as a `MaskBox` reason. |
| `Masker.strippedPNG` | `Sources/CheapshotCore/Mask/Masker.swift:61` | No test calls it directly; `StripMetadataTests` reaches it through `cheapshot allow` (`Tests/CheapshotCLITests/StripMetadataTests.swift:182`, caller `Sources/CheapshotCLI/Runner.swift:374`). |
| `Masker.pad` | `Sources/CheapshotCore/Mask/Masker.swift:700` | Mentioned in a comment in `OCRBandingTests.swift:177` but never called. |
| `Pipeline.ruleSelection` | `Sources/CheapshotCore/Pipeline/Pipeline.swift:58` | No direct test call; exercised through `Pipeline.redactor`. |
| `Pipeline.decodeText` | `Sources/CheapshotCore/Pipeline/Pipeline.swift:804` | No test calls it. |
| `Pipeline.InputKind` | `Sources/CheapshotCore/Pipeline/Pipeline.swift:643` | Named only in a test-method name (`Tests/CheapshotCLITests/RunnerTests.swift:785`); its cases are checked through `Pipeline.kind(ofPath:)`. |
| `PDFSource.Failure` | `Sources/CheapshotCore/PDF/PDFSource.swift:51` | No test names it; `PDFSource.pages` throws it. |
| `PDFSource.renderScale` | `Sources/CheapshotCore/PDF/PDFSource.swift:57` | Named only in comments (`Tests/CheapshotCoreTests/PDFSourceTests.swift:597`, `Tests/CheapshotCoreTests/PDFPixelSizePinTests.swift:54`); its value is pinned through `pixelSize` (16,384 pt to 32,768 px). |
| `PDFSource.minimumLinePairs` | `Sources/CheapshotCore/PDF/PDFSource.swift:60` | Named only in a comment and an assertion message (`Tests/CheapshotCoreTests/PDFLayerMissTests.swift:8`, `:15`); the floor is pinned by that file's boundary tests. |
| `PDFSource.missingLineShare` | `Sources/CheapshotCore/PDF/PDFSource.swift:66` | Named only in comments (`Tests/CheapshotCoreTests/PDFLayerMissTests.swift:8`, `:23`); the strict `>` boundary is pinned by that file. |
| `PDFLane` | `Sources/CheapshotCore/PDF/PDFSource.swift:12` | No test names the type; tests build pages with `.text` and `.scan`. |
| `Redact.OutputFormat` | `Sources/CheapshotCore/Redact/Redact.swift:48` | Named only in a test-method name (`Tests/CheapshotCoreTests/MetadataCanaryTests.swift:257`); tests set `.fixed(...)` and `.sameAsSource`. |
| `PasteboardClipboard.imageTypes` | `Sources/CheapshotCore/Clipboard/Clipboard.swift:68` | No test reference; the CLI tests use a fake `ClipboardSource`. |
| `Pipeline.PDFRead` | `Sources/CheapshotCore/Pipeline/Pipeline.swift:601` | No test names the type; tests read the value `Pipeline.read` returns in its `.pdf` case. |
| `Pipeline.ReadResult` | `Sources/CheapshotCore/Pipeline/Pipeline.swift:717` | No test names the type; tests match its `.text`, `.image` and `.pdf` cases. |
| `Redact.Published` | `Sources/CheapshotCore/Redact/Publish.swift:76` | No test names the type; `PublishTests` reads its `bytes` and `sha256`. |
| `Redact.PDFPageReport` | `Sources/CheapshotCore/Redact/RedactPDF.swift:108` | No test names the type; `RedactPDFTests` reads `copy.pages`. |
| `VideoSegment` | `Sources/CheapshotCore/Video/VideoTranscriber.swift:4` | No test names the type; segments arrive through `VideoTranscript`. |
| `VideoTranscript` | `Sources/CheapshotCore/Video/VideoTranscriber.swift:10` | No test names the type; tests read the properties `transcribe` returns. |

## Follow-ups

1. Inventory `CheapshotPortable` separately. `Exports.swift:3` re-exports it, so `import CheapshotCore` exposes that module's public API too; this document covers only `Sources/CheapshotCore`.
2. Decide whether the threshold constants `PDFSource.renderScale`, `PDFSource.minimumLinePairs` and `PDFSource.missingLineShare` need to be public. Their values are already pinned through behaviour (`Tests/CheapshotCoreTests/PDFLayerMissTests.swift`, `Tests/CheapshotCoreTests/PDFPixelSizePinTests.swift:54`), and inside this package only `CheapshotCore` reads them, so making them internal would shrink the surface without changing a caller here (an outside client of the `CheapshotCore` product was not checked).
3. Add a direct test or lower the visibility of `Masker.strippedPNG` and `Masker.pad`. `strippedPNG` is called from another module, `CheapshotCLI` (`Sources/CheapshotCLI/Runner.swift:374`), so `internal` would break that build; the lowest level that still compiles is `package`. It has no direct test, but `cheapshot allow` drives it in `Tests/CheapshotCLITests/StripMetadataTests.swift:182`. `pad` is used only inside `CheapshotCore`, by `painted` (`Sources/CheapshotCore/Mask/Masker.swift:704`), so `internal` would do; tests only mention it in a comment.
4. Document platform availability in the API docs: `PasteboardClipboard` and `FFmpegFrameSource` are macOS-only, and the rest of the module builds on iOS.
5. Group the `Redact` namespace in any generated API reference. Its members live in `Publish.swift`, `Redact.swift` and `RedactPDF.swift`, so a file-ordered inventory splits one namespace across three sections.
