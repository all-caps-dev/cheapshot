# Advisory review: PR #129, clipboard defaults (CHE-170)

Reviewed commit: `5e983d2410766375d2e50010da4ef69a3629765a`, "tests: pin clipboard defaults (CHE-170) (#129)", 2026-12-03.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the commit and the tree at `e6b98f94`. `Tests/CheapshotCoreTests/ClipboardDefaultsTests.swift`, `Sources/CheapshotCore/Clipboard/Clipboard.swift`, `Tests/CheapshotCLITests/ClipboardTests.swift` and `Package.swift` are identical at both commits, so their line numbers hold at both; `.github/workflows/ci.yml` has changed since, and its line numbers below are from `e6b98f94`. The builder ran `swift build` and `swift test --filter ClipboardDefaultsTests`: 4 tests, 0 failures.

## Summary

The commit adds one file, `Tests/CheapshotCoreTests/ClipboardDefaultsTests.swift` (68 lines), and changes nothing else (commit stat: 1 file, 68 insertions). It pins the `ClipboardSource` protocol extension defaults at `Sources/CheapshotCore/Clipboard/Clipboard.swift:44-56`: the default `fileItemCount` (`Clipboard.swift:46`), `holdsFileItems` (`Clipboard.swift:48`) and `readFileURL()` (`Clipboard.swift:52-55`). Two private test-local conformers supply the inputs: `MinimalClipboard` (`ClipboardDefaultsTests.swift:12-18`) overrides none of the defaults, and `GoneFileClipboard` (`ClipboardDefaultsTests.swift:49-57`) overrides only `fileItemCount`. Four tests cover zero, one and two URLs and the two-items-one-URL case (`ClipboardDefaultsTests.swift:21-26, 29-36, 39-45, 61-67`).

The focus question is whether the tests touch the real system clipboard or depend on its state. They do not. The file imports only XCTest, Foundation and `CheapshotCore` (`ClipboardDefaultsTests.swift:1-3`), not AppKit. Neither conformer is a `PasteboardClipboard`; `readImage()` returns nil (`ClipboardDefaultsTests.swift:15, 54`) and `readFileURLs()` returns an in-memory array (`ClipboardDefaultsTests.swift:16, 55`). No `NSPasteboard`, no `CLIIO.standard`, no `privatePasteboard()` helper and therefore no `XCTSkip` (`Tests/CheapshotCLITests/ClipboardTests.swift:121-133`). Each test builds its own source, so there is no shared state and no dependence on whatever the user has copied. The class defines no `setUp`, so no shared fixture is created before its tests. Importing `CheapshotCore` does not touch the pasteboard either: the only `NSPasteboard` use in the target is inside `PasteboardClipboard` (`Clipboard.swift:58-110`), and `.general` is evaluated only when that class is constructed (`Clipboard.swift:64`).

This is a test-only change, so it cannot narrow redaction or masking: no `Sources/` file changed (commit stat). The macOS CI job runs the class, because its skip list excludes only the two slow suites (`ci.yml:58`). The four tests passed in the builder's run: `swift test --filter ClipboardDefaultsTests` ran 4 tests, 0 failures.

TLDR: the new tests are pure in-memory pins of the extension defaults; they never read or write the real clipboard.

## Correctness risks

1. **The tests pin the extension defaults, not the real conformer.** `PasteboardClipboard` overrides `fileItemCount` (`Clipboard.swift:84-86`) and inherits `readFileURL()` (`Clipboard.swift:52-55`), so its behavior is covered by the NSPasteboard tests at `Tests/CheapshotCLITests/ClipboardTests.swift:175-189` and `:243-253`, not here. Those tests need a pasteboard server and skip without one (`ClipboardTests.swift:121-133`). The new tests always run, but they prove the in-memory default, not the general pasteboard. Severity: boundary, not a defect.

2. **The two-item test depends on `fileItemCount` remaining a protocol requirement.** `GoneFileClipboard`'s override at `ClipboardDefaultsTests.swift:53` is dispatched inside `readFileURL()` (`Clipboard.swift:54`) only because `fileItemCount` is declared in the protocol at `Clipboard.swift:38`. If it were demoted to an extension-only member, the call would bind statically to the default at `Clipboard.swift:46` and the test would fail loudly rather than pass silently. That is a safe failure mode, but the test comment (`ClipboardDefaultsTests.swift:5-8`) does not state the dependency. Severity: low.

3. **The defaults are pinned on Apple platforms only.** The file sits in `CheapshotCoreTests`, which `Package.swift` declares only off Windows (`Package.swift:18-38`). The code under test is outside `#if os(macOS)` (`Clipboard.swift:44-56`), so it is platform-neutral, but the Windows CI job builds only `CheapshotPortable` and runs only its tests (`ci.yml:166-168`, `ci.yml:180-182`). A Foundation-only regression in these defaults would not be caught on Windows. Severity: low.

4. **The header is broader than the GoneFileClipboard test proves.** The comment says the tests prove the defaults "derive from `readFileURLs()`" (`ClipboardDefaultsTests.swift:5-8`), but `GoneFileClipboard` overrides `fileItemCount` (`ClipboardDefaultsTests.swift:53`), so its `holdsFileItems` derives from that override, not from `readFileURLs()`. The sentence is accurate for `MinimalClipboard`, and the paragraph does say the second conformer overrides `fileItemCount`, but the blanket "these tests prove" wording is slightly imprecise. Severity: nit.

## Test gaps

1. **The `urls.count == 1` half of the `readFileURL()` guard is not isolated.** The guard at `Clipboard.swift:54` has two conditions, `urls.count == 1` and `fileItemCount == 1`. `testOneURLButTwoFileItemsGivesNoSingleURL` (`ClipboardDefaultsTests.swift:61-67`) fails on the second condition, and `testTwoURLsGiveCountTwoAndNoSingleURL` (`ClipboardDefaultsTests.swift:39-45`) fails on both, so neither test isolates the first. A mutation to `let urls = readFileURLs(); return fileItemCount == 1 ? urls[0] : nil` passes all four tests, but it returns the first of two URLs when a conformer reports one item, and it traps on `urls[0]` for the one-gone-file case (`fileItemCount == 1`, `urls == []`). A test with `GoneFileClipboard` at `items = 1` and two URLs, expecting nil, would close it.

2. **No test for a single gone file.** The protocol comment at `Clipboard.swift:34-37` says a copied file that is gone still counts and must be reported as gone, not as an empty clipboard. `holdsFileItems` (`Clipboard.swift:48`) derives from `fileItemCount`. The current tests exercise `holdsFileItems` only with 0, 1 or 2 URLs (`ClipboardDefaultsTests.swift:21-26, 29-36, 39-45, 61-67`), and none has a non-empty `fileItemCount` with an empty URL list. A mutation to `holdsFileItems = !readFileURLs().isEmpty` passes all four tests but returns false for one gone file. A `GoneFileClipboard` at `items = 1` and `urls = []`, expecting `holdsFileItems == true` and `readFileURL() == nil`, would close it and also catch the trap in gap 1.

3. **No test for `fileItemCount == 0` with one URL.** The guard at `Clipboard.swift:54` requires `fileItemCount == 1`. The only override test sets `items = 2` (`ClipboardDefaultsTests.swift:51, 61-67`), so it pins "not 2" but not "not 0". A mutation to `urls.count == 1 && fileItemCount <= 1` passes all four tests yet returns the URL for a conformer that reports no file items. A `GoneFileClipboard` at `items = 0` and one URL, expecting nil (`ClipboardDefaultsTests.swift:49-57`), would close it.

4. **No test that the URL comes back unmodified.** `ClipboardDefaultsTests.swift:35` compares `readFileURL()` with the same `URL` value it put in, and `/a.png` is already standard, so a change to `url.standardizedFileURL` in the default (`Clipboard.swift:54`) would pass. Severity: low; the default returns `urls[0]` as-is today.

## Follow-ups

- Add the three cases above to `ClipboardDefaultsTests.swift`: one gone file (`items = 1`, `urls = []`), one item with two URLs, and zero items with one URL. Together they isolate both halves of the guard at `Clipboard.swift:54` and the `holdsFileItems` derivation at `Clipboard.swift:48`.
- Move the `ClipboardSource` protocol and its extension into `CheapshotPortable` if these defaults are meant to be pinned on Windows; that is a larger change because `PasteboardClipboard` would stay in `CheapshotCore` (`Package.swift:22-34`).
- State in the header comment (`ClipboardDefaultsTests.swift:5-8`) that the two-item test relies on `fileItemCount` staying a protocol requirement (`Clipboard.swift:38`), and that `GoneFileClipboard` proves an override is honored rather than that the default derives from `readFileURLs()`.
- No source change is needed for this PR.

## Verdict

sound with follow-ups

The tests are hermetic, they never touch the real clipboard or depend on its state, and they pass. The default implementations are correct today. The gaps are about coverage of the two guard conditions and the one-gone-file case, not about a defect in the code, so they are follow-ups rather than a fix.
