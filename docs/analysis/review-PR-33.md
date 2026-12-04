# Review of PR #33: clipboard seam (CHE-84)

Advisory review of squash commit `310f634`, merged. Nothing here ships code; no source or test
file was changed. Read with `git log -p -1 310f634`, the commit's tests, and the current tree at
`e6b98f94`. `Clipboard.swift` and `CLIIO.swift` are unchanged since the commit; the
`ClipboardTests.swift` citations are commit lines (the file grew after it). The `--clipboard` consumer was added after this commit, by #34 and #37, so the
`Runner.swift` citations below are current-tree code and are used only to show how the seam is
consumed.

**Scope.** The `ClipboardSource` protocol, `ClipboardPayload`, `PasteboardClipboard`, the
`CLIIO.clipboard` wiring, and the tests the commit adds. Three questions: whether every test can
run without touching the real pasteboard, what happens when the pasteboard holds several types,
and whether `Clipboard.swift` has a platform guard gap.

**TLDR:** The seam keeps tests off the general pasteboard, and redaction never gets weaker
because every read path is conservative. It is sound. The follow-ups are a non-atomic file-URL
guard in `readImage`, a fixed type order that can pick a TIFF preview over a full JPEG or HEIC,
and tests missing for mid-read copies, multi-item Finder copies, failed writes and the
non-macOS test guard.

## Summary

The commit adds `ClipboardPayload` (`Sources/CheapshotCore/Clipboard/Clipboard.swift:13-18`),
the `ClipboardSource` protocol with its default `fileItemCount`, `holdsFileItems` and
`readFileURL` helpers (`Clipboard.swift:21-56`), a macOS `PasteboardClipboard`
(`Clipboard.swift:58-109`), and `CLIIO.clipboard` (`Sources/CheapshotCLI/CLIIO.swift:19-22`),
which defaults to nil in `init` (`CLIIO.swift:24-30`) and is wired to the general pasteboard
only in `standard` (`CLIIO.swift:32-40`, `44-50`). The tests add an in-memory `FakeClipboard`
(`Tests/CheapshotCLITests/ClipboardTests.swift:9-53`) and 20 test methods, 13 of them on a
UUID-named `NSPasteboard` released in a teardown block (`ClipboardTests.swift:89-101`).

On the first question, yes. A test or embedder that builds its own `CLIIO` gets `clipboard ==
nil` (`CLIIO.swift:26`), only `standard` wires `PasteboardClipboard(.general)`
(`CLIIO.swift:39`, `44-50`), and the integration tests never use the general pasteboard
(`ClipboardTests.swift:89-101`). The one test that names `CLIIO.standard` only builds the
wrapper and asserts its type (`ClipboardTests.swift:64-67`); constructing `PasteboardClipboard`
stores an `NSPasteboard` reference without reading it (`Clipboard.swift:64`). The private
pasteboard is still a real pasteboard server, so the tests skip when the machine has none
(`ClipboardTests.swift:93-97`), which is the right trade: the seam is exercised against AppKit
without disturbing the user's clipboard.

On the second question, priority is a fixed type list, PNG, TIFF, JPEG, HEIC
(`Clipboard.swift:68-70`), asked for in order (`Clipboard.swift:78-80`), with any file URL
hiding every image (`Clipboard.swift:77`). The ordering is deliberate and tested only on a
single pasteboard item (`ClipboardTests.swift:125-132`); the multi-item and multi-representation
cases are in Test gaps.

On the third question, `Clipboard.swift` has no guard gap. The only AppKit import and the only
`NSPasteboard` code sit inside `#if os(macOS)` (`Clipboard.swift:2-4`, `58-109`), while the
protocol and payload are platform-neutral, so CheapshotCore still builds for iOS. The gap is in
the test file, which imports AppKit unconditionally and asserts the macOS clipboard without a
guard (`ClipboardTests.swift:2`, `64-67`). That is safe today because the CLI targets are
macOS-only (`Package.swift:43-46`), but on a non-macOS host the file would not compile, since
neither AppKit nor `PasteboardClipboard` exists there, rather than skip.

## Correctness risks

1. `readImage` checks for file items and then reads image bytes as two separate pasteboard
   accesses (`Sources/CheapshotCore/Clipboard/Clipboard.swift:74-82`). If the clipboard changes
   between `holdsFileItems` (`Clipboard.swift:77`) and `data(forType:)`
   (`Clipboard.swift:78-80`), the guard is stale: an image-only clipboard can turn into a
   Finder copy and the loop returns the file's icon TIFF. The current consumer brackets only
   the file-URL and item-count pair (`Sources/CheapshotCLI/Runner.swift:789-792`), reads the
   image outside any bracket (`Runner.swift:846`), and checks the change count only before a
   write (`Runner.swift:919`). So a plain `--clipboard` run can OCR an icon instead of the
   copied file. The window is narrow, but it breaks the protocol's promise that "file URLs
   always win" (`Clipboard.swift:25-28`).

2. `fileItemCount` counts items whose declared types include `.fileURL`
   (`Clipboard.swift:84-86`), while `readFileURLs` drops an item whose bytes do not decode to
   a file URL (`Clipboard.swift:93-98`). A stale or malformed file-url item therefore hides a
   usable image (`Clipboard.swift:77`) and makes the consumer report that the copied file can
   no longer be found (`Runner.swift:798`). This is conservative, so it never reads less than
   main, but the message can be wrong and a readable image is refused.

3. The fixed type order puts TIFF ahead of JPEG and HEIC (`Clipboard.swift:68-70`). A clipboard
   that offered a small TIFF preview beside a full JPEG or HEIC would return the preview, so OCR
   could miss text that the full image carries (no app that does this was identified). A
   pasteboard that holds only PDF data matches none of the four types and reads as nothing
   (`Clipboard.swift:68-70`, `78-81`); most apps that copy PDF data also add TIFF or PNG, which
   is read. Neither case weakens redaction; both can reduce what is
   read.

4. Only `public.file-url` is read (`Clipboard.swift:84-85`, `93-94`). A file copied from an app
   that still writes only `NSFilenamesPboardType`, if the pasteboard server does not translate it
   to file-url items (not checked), gives `fileItemCount == 0` and no URL, so
   `readImage` can fall through to a TIFF icon (`Clipboard.swift:74-80`) or the run reports
   that nothing is on the clipboard. Again conservative, but a silent read of the wrong pixels
   is possible.

5. `replace(with:)` clears before it writes (`Clipboard.swift:101-108`). A failed `setString`
   or `setData` leaves an empty clipboard and returns false, and the original cannot be
   restored. This is documented in the protocol (`Clipboard.swift:39-41`) and the current
   consumer says so (`Runner.swift:923-924`), so it is a contract to preserve, not a defect.

## Test gaps

1. The change-count race is not exercised by this commit. `onRead` (`ClipboardTests.swift:19-20`,
   `34`) and `userCopied` (`ClipboardTests.swift:27`) exist but no test in the file uses them;
   only `replace` moves the count in a test (`ClipboardTests.swift:50`, exercised at `75-83`). The seam's central guarantee,
   read the count before OCR and again before a write (`Clipboard.swift:22-24`), has no test
   here. The later `ClipboardModeTests` covers the read bracket in the current tree
   (`Tests/CheapshotCLITests/ClipboardModeTests.swift:196-208`) and `ClipboardOutTests` the write
   guard (`Tests/CheapshotCLITests/ClipboardOutTests.swift:159-182`), not this commit.

2. A multi-item Finder copy is untested. `testFileURLHidesTheFinderIcon` puts the file URL and
   the TIFF icon on one item (`ClipboardTests.swift:182-193`). Finder on current macOS can
   write the file URL and the icon as separate items, and no test covers URL on item 1 with an
   image on item 2.

3. Cross-item priority is untested. `testPrefersPNGOverTIFF` declares both types on one item
   (`ClipboardTests.swift:125-132`); no test proves that a PNG on a later item beats a TIFF on
   an earlier one, which is what `data(forType:)` does (`Clipboard.swift:78-80`).

4. `replace` returning false is untested. `FakeClipboard.replace` always returns true
   (`ClipboardTests.swift:42-51`), so the failure contract (`Clipboard.swift:39-41`,
   `101-108`) has no test in this commit. The current tree adds `failWrites` to the fake
   (current `ClipboardTests.swift:29-30`, `78`) and drives it through the CLI
   (`ClipboardOutTests.swift:270-277`); the real seam's false return is still untested.

5. The empty-data fallback is untested. The `!data.isEmpty` skip
   (`Clipboard.swift:79`) has no test where a declared image type is empty and a later type
   should be read.

6. A web URL item is only half checked. `testWebURLIsNotAFileURL` asserts `readFileURL` is nil
   (`ClipboardTests.swift:248-252`) but not `fileItemCount == 0`, nor that such an item leaves
   `readImage` free to return an image (`Clipboard.swift:84-86`, `77`).

7. Order with an unresolvable middle item is untested. `readFileURLs` promises clipboard order
   (`Clipboard.swift:30-33`), but only the all-resolvable two-URL case is tested
   (`ClipboardTests.swift:150-157`).

8. The macOS guard gap in the test: `import AppKit` is unconditional
   (`ClipboardTests.swift:2`) and `testStandardCLIIOHasThePasteboardOnMacOS` is not wrapped in
   `#if os(macOS)` (`ClipboardTests.swift:64-67`). On a non-macOS test host the file would not
   compile, rather than skip. Today the CLI test target is macOS-only (`Package.swift:43-46`), so this is
   latent.

9. No test proves that a non-clipboard run through `CLIIO.standard` never reads the general
   pasteboard. The claim that building the wrapper reads nothing is a comment
   (`ClipboardTests.swift:65`; `CLIIO.swift:42-43`), and only the default-nil path is tested
   (`ClipboardTests.swift:58-62`).

## Follow-ups

1. Read one `pasteboardItems` snapshot in `readImage`: decide the file-URL question and scan
   the image types on the same array, so the guard cannot go stale (risk 1,
   `Clipboard.swift:74-82`).
2. Decide what to do with PDF data on the pasteboard. Adding `com.adobe.pdf` or `public.pdf` to
   the seam, or a separate document read, would cover a PDF-only copy (risk 3,
   `Clipboard.swift:68-70`).
3. Handle `NSFilenamesPboardType` or document that legacy file copies are not supported
   (risk 4, `Clipboard.swift:84-85`).
4. Add a size cap and, if a lazy pasteboard owner can block, a read timeout around
   `data(forType:)` (`Clipboard.swift:78-80`).
5. Add tests for the gaps above: a mid-read copy through `onRead`, a two-item Finder copy,
   cross-item priority, a failed `replace`, the empty-data fallback, `fileItemCount` for a web
   URL, and order with an unresolvable middle item.
6. Guard the macOS-only test with `#if os(macOS)` or make it skip, and add an iOS
   `ClipboardSource` over `UIPasteboard` when the app needs one. The protocol already compiles
   for iOS, so the seam is ready for it (`Clipboard.swift:21-56`).

## Verdict

sound with follow-ups

The seam is correctly built: the general pasteboard is wired only
in `CLIIO.standard`, every test path can run against a fake or a private named pasteboard, and
all read paths are conservative, so this commit cannot redact or paint less than main. The
follow-ups are quality and race hardening: a non-atomic file-URL guard in `readImage`, a fixed
type order that can choose a preview over a full image, legacy and PDF pasteboard types, and
the missing tests listed above.
