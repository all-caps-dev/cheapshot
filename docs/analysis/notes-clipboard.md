# Clipboard input and output behaviour (advisory)

Read-only analysis for CHE-659. No source or test file was changed. Written against origin/main a63fa96d; line numbers rechecked at e5a2ec19, where every cited file is unchanged. Every claim cites file:line; where a claim covers a range, the range is the whole construct it describes. Bare source names mean `Sources/CheapshotCore/Clipboard/Clipboard.swift`, `Sources/CheapshotCLI/Runner.swift`, `Sources/CheapshotCLI/Options.swift`, `Sources/CheapshotCLI/CLIIO.swift` and `Sources/CheapshotCore/Pipeline/Pipeline.swift`; bare test names are under `Tests/CheapshotCLITests/` except `ClipboardDefaultsTests.swift` (`Tests/CheapshotCoreTests/`).

## Purpose

The clipboard seam exists for `cheapshot --clipboard` (NOV-155, CHE-84) and, later, the Mac app's hotkey action (Clipboard.swift:6-8). The CLI talks to a `ClipboardSource`; tests hand it a fake and the shipped binary hands it the general pasteboard (Clipboard.swift:6-10, CLIIO.swift:88-111).

Only two kinds of input are ever read: image bytes and file URLs. Clipboard text is never read, because a copied password has no keyword beside it for a rule to match, and printing it would hand it to whoever ran the command (Clipboard.swift:8-10). `readImage()` returns image bytes or nil and never text (Clipboard.swift:25-29); the macOS implementation asks for four image types by name rather than letting `NSImage(pasteboard:)` accept PDF and text-backed types (Clipboard.swift:66-70, 74-82).

Output is limited to two payload shapes: redacted text as plain UTF-8, or a masked PNG written as `public.png` (Clipboard.swift:13-18). `replace(with:)` clears the pasteboard and writes that payload as its only item (Clipboard.swift:39-41, 101-108).

The protocol's read surface is `changeCount` (Clipboard.swift:21-24), `readImage()` (Clipboard.swift:25-29), `readFileURLs()` (Clipboard.swift:30-33) and `fileItemCount` (Clipboard.swift:34-38). The extension supplies defaults for `fileItemCount`, `holdsFileItems` and `readFileURL()` and `readFileURL()` counts by file items, so two copied files with one gone never yields the survivor (Clipboard.swift:44-55).

The CLI exposes the mode as `Options.Command.clipboard` (Options.swift:22-23) and dispatches it to `runClipboard` (Runner.swift:42-45, 797). `CLIIO.clipboard` defaults to nil so a test or embedder never touches the real pasteboard by accident; only `CLIIO.standard` wires up `PasteboardClipboard(.general)` (CLIIO.swift:28-31, 43-49, 88-111).

## Flow

1. Parse and gate. `--clipboard` sets the mode flag (Options.swift:283) and `--clipboard-out` sets the write-back flag (Options.swift:284). The parser refuses `--clipboard` combined with another input mode, leftover files, `--raw`, `--pages`, ledger flags or `--frames-at` (Options.swift:340-348); `--raw` is refused because a clipboard run always redacts (Options.swift:345). `--clipboard-out` without `--clipboard` is a usage error (Options.swift:358). With `--clipboard-out` the confidence floor can be raised but not lowered below the default (Options.swift:349-353; default `minConfidence` is 0.3 at Options.swift:31).
2. Wire the source. The runner takes `io.clipboard`, and a nil source fails with "not supported on this platform" (Runner.swift:809). On macOS `standardClipboard()` returns `PasteboardClipboard(.general)` and building it reads nothing (CLIIO.swift:103-111).
3. Read the change count before anything else, so a copy the user makes during a slow read can be detected later (Runner.swift:810-812). The run then brackets two separate pasteboard reads, `readFileURLs()` and `fileItemCount`, with a change-count check; a change between them fails with "the clipboard changed while it was being read; try again" (Runner.swift:826-835).
4. Refuse more than one copied file: the check uses both the resolved URL count and the file item count, so two copied files with one gone are still refused (Runner.swift:836-838). A single file item that yields no URL is reported as gone, and the Finder icon stays unread (Runner.swift:839-842).
5. A copied file runs through the normal file readers. A PDF goes to `Pipeline.readPDF` (Runner.swift:851-865) and an image to `Pipeline.readImage(path:)` (Runner.swift:866-886); a copied PDF returns redacted text, a copied image returns a mask source closure (Runner.swift:877-880). The file's path comes from the clipboard, so messages name it only as "the file copied to the clipboard" and never print it (Runner.swift:843-845, 855-870).
6. With no file URL, image bytes are read from the clipboard (Runner.swift:887) and go to `Pipeline.readImage(data:)` (Runner.swift:888-891). The mask source closure re-loads the same bytes through `ImageLoader.load(data:)` (Runner.swift:896-899). If neither a file nor image bytes are present, the run fails with a message that points at `pbpaste | cheapshot --text -` because clipboard text is never read (Runner.swift:905-907).
7. The read is recorded on the ledger the way a file read is, blank or not (Runner.swift:909-910), and `--stats` reports the same figures (Runner.swift:911-914).
8. Blank text is a failed run, not an empty success (Runner.swift:915-917). The exit code depends on the retry: a blank copied PDF is exit 1 (Runner.swift:863-865); a blank image that was not retried is exit 1 (Runner.swift:881-884, 900-903); a screenshot-like image that was retried and still read blank is exit 3 (Runner.swift:881-884, 900-903).
9. Write-back only when `--clipboard-out` is set (Runner.swift:920). For an image the run loads the pixels again (Runner.swift:928-930), runs the same masker `cheapshot mask` uses through the `maskForClipboard` seam (Runner.swift:775-780, 931-933), and encodes the masked image with `Masker.pngData` (Runner.swift:944). A masker `unconfirmed` failure exits 3 and leaves the clipboard alone; any other masker error exits 1 (Runner.swift:934-942). For a copied PDF the payload is the already-redacted text, never the raw read (Runner.swift:947-951).
10. The `--json` result is serialized before the write, so nothing that can fail is left for after the clipboard is replaced (Runner.swift:952-959). A second change-count check against the start count refuses a write when the user copied something during OCR or masking (Runner.swift:960-962). `replace(with:)` clears first, then writes one item; a failed write has therefore already removed the original, and the message says so (Runner.swift:963-966, Clipboard.swift:101-108).
11. Once the write succeeds the run prints a warning that clipboard history and Universal Clipboard may still hold the original (Runner.swift:967-968), prints the already-built JSON or the text, and returns 0 (Runner.swift:969-971). Read mode, without `--clipboard-out`, prints text or JSON and never writes (Runner.swift:972-978).

The seam's own precedence is enforced in `PasteboardClipboard`: `readImage()` returns nil whenever any item carries a file URL (Clipboard.swift:74-82), `fileItemCount` counts items whose types contain `public.file-url` (Clipboard.swift:84-86), and `readFileURLs()` decodes `public.file-url` by hand, rejects non-file URLs, resolves Finder file reference URLs through `filePathURL`, and drops items that no longer resolve (Clipboard.swift:88-99). Image types are tried in the order PNG, TIFF, JPEG, HEIC, and empty data is skipped (Clipboard.swift:68-70, 78-80).

## Edge cases

| Case | Behaviour | Source |
|---|---|---|
| Finder copy also puts the file's icon on the clipboard | The file URL wins and the icon is never read | Clipboard.swift:74-82; tested at ClipboardModeTests.swift:148-157 and ClipboardTests.swift:214-225 |
| Two or more copied files | Refused with exit 1; the icon is never read; nothing written | Runner.swift:836-838; tested at ClipboardModeTests.swift:159-173 and ClipboardOutTests.swift:239-249 |
| One copied file that no longer resolves | Reported as gone, exit 1; the icon stays hidden | Runner.swift:839-842; tested at ClipboardModeTests.swift:175-183 and ClipboardTests.swift:227-241 |
| Two file items with one gone | Still refused as more than one file, so the survivor is not read | Runner.swift:836-838; tested at ClipboardModeTests.swift:185-195 and ClipboardTests.swift:243-253 |
| A copy lands between the URL read and the item count | The bracket check fails and the run exits 1 | Runner.swift:830-835; tested at ClipboardModeTests.swift:197-209 |
| A copy lands during OCR or masking, before the write | The write guard refuses it; nothing is written | Runner.swift:960-962; tested at ClipboardOutTests.swift:160-210 |
| Clipboard holds text only | Exit 1, text never printed, clipboard untouched | Runner.swift:905-907; tested at ClipboardModeTests.swift:225-237 and ClipboardTests.swift:135-142 |
| A web URL on the clipboard | Not a file URL, so it does not count as a copied file | Clipboard.swift:95; tested at ClipboardTests.swift:280-284 |
| PNG, TIFF, JPEG and HEIC preference | PNG is read ahead of TIFF; JPEG and HEIC are asked for by name | Clipboard.swift:68-70; tested at ClipboardTests.swift:157-173 |
| Blank small image | Exit 1, no retry, clipboard untouched | Runner.swift:900-903; tested at ClipboardModeTests.swift:291-301 and ClipboardOutTests.swift:212-222 |
| Blank screenshot-like image after a retry | Exit 3, clipboard untouched | Runner.swift:881-884, 900-903; tested at ClipboardModeTests.swift:303-312 and ClipboardOutTests.swift:224-229 |
| Masker cannot prove a safe copy | Exit 3 and nothing written | Runner.swift:934-938; tested at ClipboardOutTests.swift:305-311 |
| Masker fails for a canvas, render or OCR reason | Exit 1 and nothing written | Runner.swift:939-942; tested at ClipboardOutTests.swift:316-328 |
| `--json` cannot be built | Exit 1 before the write, clipboard untouched | Runner.swift:955-959; tested at ClipboardOutTests.swift:280-293 |
| The pasteboard write fails | Exit 1 and the message says the original is gone | Runner.swift:963-966, Clipboard.swift:39-41; tested with a fake at ClipboardOutTests.swift:271-278 |
| No clipboard on this platform | Exit 1 with "not supported on this platform" | Runner.swift:809; tested at ClipboardModeTests.swift:283-287 |
| `--min-conf` lowered with `--clipboard-out` | Usage error; the floor can only be raised | Options.swift:349-353; tested at ClipboardOutTests.swift:339-348 (raising is allowed at 350-356) |
| `--raw`, files, another mode, `--pages` with `--clipboard` | Usage error and the clipboard is not read | Options.swift:340-348; tested at ClipboardModeTests.swift:322-345 |
| The copied file's path | Never printed; messages say "the file copied to the clipboard" | Runner.swift:843-845, 855-870; tested at ClipboardModeTests.swift:110-121, 123-146, 269-275 |
| Clipboard history and Universal Clipboard | Disclosed as still holding the original; the seam cannot clear them | Runner.swift:967-968 |

## Test coverage

Four files pin this seam today. Counts are test functions in the file, not assertions.

| File | Tests | What it proves |
|---|---|---|
| Tests/CheapshotCLITests/ClipboardTests.swift | 20 | The fake's own contract (ClipboardTests.swift:87-115), the private-pasteboard integration path (ClipboardTests.swift:117-305), file URL precedence over the Finder icon (ClipboardTests.swift:214-225), unresolvable items (ClipboardTests.swift:227-253), web URLs not counting (ClipboardTests.swift:280-284), and `replace` clearing then writing one item (ClipboardTests.swift:286-305). |
| Tests/CheapshotCLITests/ClipboardModeTests.swift | 25 | Read mode end to end through `FakeClipboard`: redaction, parity with a file read on text, counts and ledger (ClipboardModeTests.swift:65-108), copied file and PDF reads without paths (ClipboardModeTests.swift:110-146), precedence, the multi-file and gone-file refusals, the change race, blank handling, usage errors and the `--raw` parser gate (ClipboardModeTests.swift:148-360). |
| Tests/CheapshotCLITests/ClipboardOutTests.swift | 22 | Write-back: a masked PNG for image bytes and copied image files (ClipboardOutTests.swift:98-121), redacted text for a copied PDF (ClipboardOutTests.swift:125-138), the rules mark on the write path (ClipboardOutTests.swift:144-156), no write on a change race, blank read, text-only clipboard, multi-file or gone-file refusal, failed write, failed JSON build, and masker failures (ClipboardOutTests.swift:160-335). The masked PNG is checked chunk by chunk against an allowlist and re-read with redaction off to prove the secret is gone from the pixels (ClipboardOutTests.swift:83-94). |
| Tests/CheapshotCoreTests/ClipboardDefaultsTests.swift | 4 | The protocol extension defaults derive from `readFileURLs()`, and `readFileURL()` refuses the survivor of a two-file copy (ClipboardDefaultsTests.swift:20-67). |

Every claim in the tables above points at a test, with four gaps. First, `PasteboardClipboard.replace` returning false has no test on a real pasteboard; only `FakeClipboard.failWrites` exercises that branch (ClipboardTests.swift:74-84, ClipboardOutTests.swift:271-278). Second, HEIC and JPEG are tested for the bytes being handed back (ClipboardTests.swift:166-173), not for those bytes being decodable by `Pipeline`. Third, TIFF winning over JPEG is not pinned; only PNG winning over TIFF is (ClipboardTests.swift:157-164). Fourth, the clipboard history and Universal Clipboard warning (Runner.swift:967-968) has no test; no clipboard test checks that stderr line.

## Follow-ups

Advisory only; nothing here was changed.

1. Add a real-pasteboard test for `replace` returning false. Today the false branch at Clipboard.swift:105-106 is reached only through the fake's `failWrites` (ClipboardTests.swift:74-84), so the shipped pasteboard path's failure return is unproven.
2. Pin the image-type order beyond PNG over TIFF. The preference list is PNG, TIFF, JPEG, HEIC (Clipboard.swift:68-70); only the first pair is tested (ClipboardTests.swift:157-164). A test with TIFF plus JPEG would lock the middle of the list.
3. Prove HEIC and JPEG bytes actually decode. `readImage()` hands back bytes by UTI name (Clipboard.swift:78-80) and the test only compares bytes (ClipboardTests.swift:166-173); a small decode test would catch a platform that writes a HEIC that `Pipeline` cannot read.
4. Decide whether a conformer without a `fileItemCount` override should be forced to implement it. The extension default counts resolved URLs (Clipboard.swift:44-46), so a gone file looks like an empty clipboard unless the conformer overrides it, which `PasteboardClipboard` does (Clipboard.swift:84-86). `ClipboardDefaultsTests` pins the default (ClipboardDefaultsTests.swift:20-45) but does not warn a future conformer.
5. Consider a size cap for clipboard image bytes. The bytes are held in `data` and captured by the mask closure for the whole run (Runner.swift:887-899) while the decoded pixels also exist at Runner.swift:928-929, so a very large image sits in memory twice. No size cap is applied to clipboard bytes; image file reads have none either (Pipeline.swift:355-363), and only text files are capped (Pipeline.swift:765-767).
6. Note the missing app caller. The seam comment names the Mac app's hotkey action (Clipboard.swift:6-8), but the only callers in this tree are the CLI (Runner.swift:42-45, 797) and `CLIIO` (CLIIO.swift:28-31, 105-111). When the app lands, it should reuse this seam rather than a second pasteboard wrapper.
7. Keep the `replace` failure semantics as they are unless a card says otherwise. Clearing first means a failed write loses the original (Clipboard.swift:101-108), which the CLI discloses (Runner.swift:963-966); a switch to `writeObjects` with one item would change that message contract and should be its own change.
