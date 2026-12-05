# Review: PR #34 (cfebb89, CHE-85): `cheapshot --clipboard` read mode

Line numbers are from commit cfebb89 unless marked "current tree" (e6b98f94). The clipboard
seam (`Sources/CheapshotCore/Clipboard/Clipboard.swift`) is identical in the two, so its
citations apply to both. `Tests/CheapshotCLITests/ClipboardTests.swift` grew after the commit
(PR #37 added to `FakeClipboard`), so its citations are current-tree lines; `OCR.swift` and
`Pipeline.swift` also changed, and their citations are current-tree lines too. The seam itself
came in with #33 and is not part of this commit's diff; it is cited here because the mode's
behaviour on odd clipboard contents is set by it.

## Summary

PR #34 (squash commit cfebb89, CHE-85, stacked on #33) adds `cheapshot --clipboard`. The parser
takes it as its own input: `--raw`, files, `--pages`, `--text`, `--video`, `--newest`,
`--cleanshot`, `--ledger`, `--migrate`, `--days`, `--by-mode`, `--frames-at` and `--chapters`
are all refused rather than ignored (`Sources/CheapshotCLI/Options.swift:282-293`,
`:270-278`). The runner reads one file copied in Finder first, an image or a PDF, else image
bytes from the pasteboard, and never clipboard text (`Sources/CheapshotCLI/Runner.swift:572-683`).
It always redacts, with a nil-redactor backstop that fails closed (`Runner.swift:40`), and it
never writes the clipboard in read mode. Blank text is a failed run, exit 1, or the new exit 3
when a screenshot-like image is still blank after the retry (`Runner.swift:645-649`,
`:660-664`), documented in the usage text (`Sources/CheapshotCLI/Output.swift:22-25`, `:64-65`)
and the changelog.

`ClipboardModeTests` (24 test methods) drives the real entry point: `CLI.run` with a
`FakeClipboard` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:20-27`), so the parser, the
runner, the Pipeline read, the redactor, the ledger and the JSON envelope are all real. Only the
pasteboard is a fake. The real pasteboard wrapper has its own tests against a private
`NSPasteboard` (current tree `ClipboardTests.swift:117-305`), so the seam is covered, but nothing tests the
seam and the runner together.

The mode meets its claims on the paths it names. Every risk below is about which clipboard
contents get read or how a failure is reported; none is a redaction leak, and none changes the
exit code on an ordinary image or file read.

## Correctness risks

1. A clipboard holding several images is read as one image, silently.
   `PasteboardClipboard.readImage()` asks `pasteboard.data(forType:)` for PNG, TIFF, JPEG and
   HEIC (`Clipboard.swift:74-82`), and that call returns the data from the first item holding
   the type. Copying several images in Photos or Preview therefore hands the runner one of them
   with no message, while copying several files is refused outright
   (`Runner.swift:606-608`). The protocol has no image-item count (`Clipboard.swift:21-42`), so
   the runner cannot detect it. Nothing is redacted less, but the wrong image can be read, and
   the run does not say so.

2. A clipboard that holds only a PDF is refused as "no image on the clipboard". The seam's
   `imageTypes` list has no `com.adobe.pdf` (`Clipboard.swift:68-70`), and the fallback message
   at `Runner.swift:666` says there is no image. An app that puts only PDF data on the
   pasteboard lands here (most apps that copy PDF data also add TIFF or PNG, which the seam does
   read; which apps copy PDF alone was not checked), so the one file type the mode documents as
   supported when it is a file is unsupported when it arrives as clipboard bytes. The message is also misleading: something is on the clipboard, just not in
   a type the seam asks for.

3. The change-count bracket can fail a healthy run. `Runner.swift:600-605` refuses when
   `changeCount` moves between the file-URL read and the item count. Any background app that
   writes the pasteboard in that window, such as a clipboard manager or a sync tool, bumps the
   same counter, so a run exits 1 with "the clipboard changed while it was being read" even
   though the content the user copied is still there. Refusing a true interleaving is right;
   the gap is that there is no retry of the two reads before failing.

4. The image read sits outside the bracket. The bracket closes at `Runner.swift:603-605`, and
   `clip.readImage()` runs later at `:651`. If the user copies a file in between, the real seam
   returns nil because any file item hides the image (`Clipboard.swift:74-82`), and the run
   reports "no image on the clipboard" (`Runner.swift:666`) although a file was just copied. No
   wrong text is printed, but the error names the wrong cause and a retry would succeed. The
   current tree keeps the same gap (`Runner.swift:789-794`, `:846`).

5. The generic catch prints whatever error it gets, while the doc comment promises the copied
   file's path is never printed. `Runner.swift:639-640` turns any error other than
   `unreadableImage` into "file copied to the clipboard: \(error)". Today that is safe:
   `Pipeline.readImage(path:)` (current tree `Sources/CheapshotCore/Pipeline/Pipeline.swift:347-350`) throws
   only `ReadError.unreadableImage`, handled on the line above, or an `OCR.Failure`, whose
   description is the message it was built with (current tree
   `Sources/CheapshotCore/OCR/OCR.swift:10-18`, `:408`) and carries no path. So the promise holds today, but the catch prints whatever
   arrives, and nothing in it enforces the promise. A future error type on that path, or a
   reader swapped in for `ImageLoader` that lets a Foundation error through, would print the
   copied file's name in its `localizedDescription`.

6. The copied file is routed by name, not by content. `Runner.swift:621` sends a copied file
   to the PDF reader only when its extension is "pdf", the same rule the file lane uses
   (`Runner.swift:478`). A PDF saved without an extension fails as "cannot read the file copied
   to the clipboard as an image", and a `.pdf`-named file that holds something else fails as
   "cannot read the PDF copied to the clipboard". The current tree still routes by name: it asks
   `Pipeline.kind(ofPath:)` at `Runner.swift:810`, which maps the extension through UTType and,
   for a symlink, uses the link target's name (current tree `Pipeline.swift:642-654`, CHE-253).
   An extensionless PDF still fails as an image there; only a symlink's own name stopped
   mattering.

7. Video-only knobs are accepted and ignored. `Options.swift:233-235` take `--scene`,
   `--max-frames` and `--dedupe`, and the clipboard block (`:282-293`) never looks at them, so
   `cheapshot --clipboard --scene 0.9` exits 0 and the value does nothing. The same block
   already refuses `--frames-at` and `--chapters` as video-only (`:290`), so the stated policy
   of refusing rather than ignoring is applied to two of five video flags.

8. The two-file refusal has a dead clause. `Runner.swift:606` also tests
   `fileURLs.count > 1`, which cannot be true when `fileItems > 1` is false: the seam resolves
   a URL only from an item carrying `.fileURL` and counts every such item
   (`Clipboard.swift:84-99`), so resolved URLs never outnumber file items. The clause is
   harmless and does cover a custom `ClipboardSource` that breaks the seam's contract, but a
   reader should not take it as an independent second guard.

## Test gaps

1. No test runs the real `PasteboardClipboard` through `CLI.run`. `ClipboardModeTests` builds
   a `FakeClipboard` and injects it into `CLIIO` (`ClipboardModeTests.swift:20-27`), so the
   runner, parser, Pipeline and ledger are real but the seam is a hand-written model. The real
   seam is tested only in isolation (`ClipboardTests.swift:117-305`), and the fake's precedence
   rules are asserted to match it by comment rather than by test
   (`ClipboardTests.swift:54-60`). A change to `PasteboardClipboard.readImage`'s precedence or
   to `fileItemCount` that the fake does not mirror would pass every runner test. The
   `privatePasteboard()` helper needed for the missing integration test already exists
   (`ClipboardTests.swift:121-133`).

2. A multi-image clipboard is untested and unmodellable. `FakeClipboard` holds a single
   `image` (`ClipboardTests.swift:10`, the same line at the commit), so no runner test can express two image items, which
   is why risk 1 is invisible. A seam test that writes two PNG items to a private pasteboard
   would show that only the first comes back (`Clipboard.swift:74-82`).

3. A PDF-only pasteboard is untested. `ClipboardTests.swift:135-142` proves text is never
   read, but no test puts a `com.adobe.pdf` item on a private pasteboard, so neither
   `readImage()` returning nil nor the runner's "no image on the clipboard" message
   (`Runner.swift:666`) is pinned for that case (risk 2).

4. The copied-file unreadable path is untested. `ClipboardModeTests.swift:255-260` covers a
   copied file that is gone, which is the exists guard at `Runner.swift:617-619`, but no test
   copies a corrupt image or a text file, so neither the "cannot read the file copied to the
   clipboard as an image" branch (`Runner.swift:639`) nor the generic catch (`:640`) has
   coverage.

5. Exit 3 for a copied file is untested. `ClipboardModeTests.swift:289-297` covers exit 3 for
   image bytes only; the copied-file branch at `Runner.swift:645-649` has no test.

6. A corrupt copied PDF is untested. `ClipboardModeTests.swift:210-220` covers a blank PDF;
   the read-failure catch at `Runner.swift:623-625` has no test.

7. No test asserts that a blank run writes its ledger line. `Runner.swift:669-670` records
   before the blank failure at `:676`, but `ClipboardModeTests.swift:277-286` asserts the JSON
   status and the exit code only, so moving the record after the failure would pass.

8. `--force-ocr`, `--min-conf` and `--stats` are untested on a copied PDF.
   `ClipboardModeTests.swift:348-352` covers `--stats` for image bytes; the PDF branch passes
   `forceOCR` and `minConfidence` (`Runner.swift:623-624`) and the stats noun is chosen from
   `pdfs.inputs` (`:673`) with no test.

9. The usage-error matrix is incomplete. `ClipboardModeTests.swift:308-331` lists
   `--frames-at` but not `--chapters` (`Options.swift:246-247`), so one of the two refused
   frame flags is unpinned. `--scene`, `--max-frames` and `--dedupe` appear in neither the
   accepted nor the refused list, so risk 7 has no test either way.

10. The nil-redactor backstop is untested. `Runner.swift:40` returns 2 when `Options` let
    `--clipboard` through with no redactor. No test constructs that state, so the line is dead
    code as far as the suite goes. It is a backstop, so this is minor.

## Follow-ups

1. Add one integration test that wires a real `PasteboardClipboard` into `CLI.run` using the
   existing `privatePasteboard()` helper (`ClipboardTests.swift:121-133`), for an image and for
   a copied file. This closes gap 1 and would catch any drift between the fake and the seam.

2. Count image items in the seam and refuse two or more the way two files are refused, or read
   the first and say so (`Clipboard.swift:74-82`, `Runner.swift:606-608`). This closes risk 1.

3. Add `com.adobe.pdf` to the types the seam reads and route it through `readPDF`
   (`Clipboard.swift:68-70`, `Runner.swift:621-635`); failing that, change the message at
   `Runner.swift:666` to "no readable image on the clipboard". This closes risk 2.

4. Retry the file-URL and item-count reads once before failing, and bracket `readImage()` with
   the change count too (`Runner.swift:600-605`, `:651`). This closes risks 3 and 4.

5. Replace the generic catch at `Runner.swift:640` with a fixed message or the
   `ReadError` description, as the PDF catch at `:625` already does. This closes risk 5.

6. Refuse `--scene`, `--max-frames` and `--dedupe` with `--clipboard`, as `--frames-at` and
   `--chapters` already are (`Options.swift:282-293`). This closes risk 7.

7. Add the missing tests listed in gaps 2 to 9: a two-image pasteboard seam test, a PDF-only
   pasteboard test, a corrupt copied image, a copied text file, exit 3 for a copied file, a
   corrupt copied PDF, the ledger line for a blank run, `--force-ocr` and `--stats` on a
   copied PDF, and `--chapters`, `--scene`, `--max-frames` and `--dedupe` in the usage matrix.

8. On the current tree, risks 1 to 7 are all still present: the clipboard lane moved down to
   `Runner.swift:768-866` and gained `--clipboard-out`, but the bracket, the generic catch, the
   name routing and the image types are unchanged. Risk 8 is a nit and can ride along with the
   follow-up 2 change.

## Verdict

sound with follow-ups

The merged mode does what it says: it reads the one copied file first, else the image on the
clipboard, never reads clipboard text, always redacts, never writes the clipboard, refuses every
conflicting input, and fails a blank read instead of printing an empty success. The tests drive
the real runner, parser, Pipeline and ledger, and the seam has its own integration tests against
a private pasteboard. The remaining issues are which clipboard contents get read when there is
more than one, a PDF-only clipboard being refused, two narrow races around the change-count
bracket, one generic error message that is not guaranteed path-free, three video flags that are
silently ignored, and the tests listed above. None of them changes the exit code or the
redaction on an ordinary image or copied file, so none blocks use; each is a follow-up.
