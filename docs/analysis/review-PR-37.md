# Advisory review: PR #37, `--clipboard-out` (CHE-86/87)

Reviewed commit: `2dd9ced5041b62fa1c4fbd26cc9ad725b15d144b`, "CHE-86/87: --clipboard-out puts the result back, same type as input (#37)", merged 2026-11-28.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the commit, the current tree at `e6b98f94`, the clipboard seam from the earlier CHE-84 change, and the tests the commit added. No build or test was run for it. Line numbers are the current tree. The clipboard lane in Runner.swift is unchanged from `2dd9ced` except that the fail and JSON paths now carry the `rules` mark and the PDF branch uses `Pipeline.kind(ofPath:)` instead of a path-extension check, so the Runner.swift cites hold at the commit modulo the line shift. Masker.swift and Pipeline.swift changed a great deal after the commit (the thin, blank first-read and blank re-read refusals, banded reads, symlink typing), so their cites are current-tree only.

**TLDR:** the lane writes only after the read succeeded, was not blank, the mask was proven, the JSON was built and the change count did not move; every refusal leaves the clipboard alone, and a failed write says the original is gone. The follow-ups are a copied text file being refused as an image, a mask that re-decodes a copied file from disk, a guard-to-write window that is not atomic, and no out-mode test that drives a real masker refusal to exit 3.

## Summary

The commit adds `--clipboard-out` (Options.swift:46, 282) and refuses it without `--clipboard` (Options.swift:356), or with a lowered confidence floor (Options.swift:349-350). In `runClipboard` it reads the change count first (Runner.swift:771), reads the clipboard through the existing file-or-image precedence (Runner.swift:789-866), fails on a blank read before writing anything (Runner.swift:876), then, only with the flag (Runner.swift:879), builds the payload, serializes `--json` before the write (Runner.swift:916), checks the change count again (Runner.swift:919) and replaces the clipboard (Runner.swift:923). The success line goes to stderr and the result to stdout (Runner.swift:927-930), so a written run exits 0 (Runner.swift:930).

The type mapping, which is the commit's stated point (Q8 A, "same type as input"):

| Input on the clipboard | Read path | Written back | Cite |
|---|---|---|---|
| Image bytes (PNG, TIFF, JPEG or HEIC) | `Pipeline.readImage(data:)` | masked PNG from `Masker.mask` plus `pngData` | Runner.swift:846-858, 881-905 |
| One copied image file | `Pipeline.readImage(path:)` | masked PNG | Runner.swift:825-839, 881-905 |
| One copied PDF | `Pipeline.readPDF` | its redacted text, page markers included | Runner.swift:810-824, 906-909 |
| One copied text file (.txt, .md, .rtf, .html) | forced through `Pipeline.readImage(path:)`, so it fails | nothing | Runner.swift:810, 827; Pipeline.swift:642-654 |
| A folder, two or more files, or a file that no longer resolves | refused before any read | nothing | Runner.swift:795-809 |
| Clipboard text only | refused, text never read | nothing | Runner.swift:864-866 |

The written item is always one item, and `replace` clears before writing (Clipboard.swift:41, 102-108), so a failed write loses the original and the message says so (Runner.swift:923-925). A copied image or PDF comes back as bytes or text, not as a file reference, which the tests assert (Tests/CheapshotCLITests/ClipboardOutTests.swift:124-140).

Why `Masker.swift` changed in a clipboard PR: the lane needs three exit outcomes (0 written, 1 nothing written and a retry will not help, 3 nothing written and a retry may help), and the masker previously reported failures as a message only. The commit adds `Failure.Kind` (Masker.swift:36-45) and tags the two refusal throws the masker had then, the blank gate (now Masker.swift:885) and the max-rounds refusal (now Masker.swift:966-967), so the CLI can branch on the kind (Runner.swift:893-901) instead of matching refusal text. The change is behaviour-neutral: only those two throws gained a tag, and the commit's Masker diff touches nothing else (no box search, `paint`, `dedupe` or `pngData` line), so the existing mask tests keep their expectations. The API risk is that the new public initializer defaults to `.error` (Masker.swift:48), which is Correctness risk 6.

## Correctness risks

1. **A copied text file is refused as an image (low, scope gap).** The lane routes only PDF and image: Runner.swift:810 checks `Pipeline.kind(ofPath:) == .pdf`, and every other kind falls through to `Pipeline.readImage(path:)` at Runner.swift:827. `Pipeline.kind` returns `.text` for .txt, .md, .rtf and .html (Pipeline.swift:642-654), and the file lane reads that kind through the dispatcher, so the "same type as input" promise has no text-in, text-out case: a copied .txt exits 1 with "cannot read the file copied to the clipboard as an image". The changelog scopes the feature to an image or a copied PDF (CHANGELOG.md:151), so this is a limit, not a regression. Failure scenario: copy a README.md in Finder, run `cheapshot --clipboard --clipboard-out`, get exit 1 and an unchanged clipboard.

2. **The masked copy is re-decoded from the file, not from the pixels the read used (low).** For a copied image file, `maskSource` calls `ImageLoader.load(path:)` again (Runner.swift:836-839), while the read used `Pipeline.readImage(path:)`, which decodes the same path (Pipeline.swift:347-350). If the file changes on disk between the read and the mask (a build writing a screenshot, an editor saving), the PNG written back can show content the printed text never described. The mask re-OCRs the new pixels, so no secret goes unpainted; the mismatch is between stdout and the pasted image, plus a second decode of a large file. Failure scenario: a screenshot file is overwritten by a second capture while the first read is still in OCR; the text printed is the first capture's, the clipboard gets the second capture masked.

3. **A copy that lands before the read bracket makes the run refuse its own input (low).** `startCount` is read at Runner.swift:771, before the bracket's `countBefore` at Runner.swift:789. A copy in that window moves the count, the bracket still passes because it compares its own two reads, the run reads the new content, and the write guard at Runner.swift:919 compares against the older `startCount`, so the run exits 1 with "clipboard changed during the read; left untouched" even though the read and the clipboard agree. The safe direction is right (nothing is overwritten), but the message is inaccurate and the result of a read the user just made is thrown away. The window is narrow: no read happens between the two count reads, only a few statements.

4. **The guard and the write are not atomic (low).** Runner.swift:919 checks the count and Runner.swift:923 replaces. A copy landing between them is cleared by `replace`, which clears before writing (Clipboard.swift:102-108). NSPasteboard has no compare-and-swap, so the window cannot be closed entirely; it is microseconds. Failure scenario: a Universal Clipboard write lands in that window and the pasted item is lost. Worth stating in the help rather than fixing.

5. **The JSON `redactions` describes the text read, not the mask (nit, reporting).** `entryOut` starts as the read entry (Runner.swift:878) and the masker's own report (Masker.swift:894-901) is discarded, while `cheapshot mask --json` reports the masker's counts and box count (Runner.swift:551). The masker builds its report to match a plain read of the same image, banded pages included (Masker.swift:890-902), but from its own second OCR pass, so the two agree unless OCR varies between the passes; no case where they differ was measured. `--json` also carries no box count, so a caller cannot see how many boxes were painted. It is not a redaction hole: the mask paints at least the boxes its own read flags (Masker.swift:880-886, 942-961).

6. **A future refusal throw can be misclassified as exit 1 (low, API).** The new public initializer defaults to `.error` (Masker.swift:48). A refusal site that forgets `kind:` becomes exit 1, whose meaning is "a retry will not help", and its message is printed by the generic catch (Runner.swift:898-901), which may name `allow`, a command with no clipboard twin. Today every refusal site is tagged (Masker.swift:832, 836, 885, 889, 966-967; 832, 836 and 889 came after this commit, and each was tagged when it was added), so this is about the next one.

7. **Exit 3 conflates "try again" with "a retry will usually repeat" (nit).** The max-rounds refusal is tagged `.unconfirmed` (Masker.swift:966-967) and exits 3 (Runner.swift:893-897), but the changelog says a retry usually repeats it (CHANGELOG.md:151). The help text says this too (Output.swift:96-97), so it is documented; the caller just cannot tell the two apart.

8. **A failed write leaves the ledger line already recorded (nit).** The ledger is written at Runner.swift:869, before the replace at Runner.swift:923. If the write fails, the ledger and `--stats` describe a run whose result never reached the clipboard. The read did happen, so the record is not false; it just has no way to say the write failed.

## Test gaps

1. **No test runs the real masker's refusals through `--clipboard-out`.** `ClipboardOutTests.swift:306` constructs `Masker.Failure(message: "OCR could not confirm a complete read", kind: .unconfirmed)` by hand, and `ClipboardOutTests.swift:318-319` builds the `.error` cases by hand. At the commit nothing asserted that the real refusals carry `.unconfirmed`. The current tree pins the tags in the Core tests (blank refusal at Tests/CheapshotCoreTests/MaskGateTests.swift:114-118, thin refusal at MaskGateTests.swift:100-104, max rounds at Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:158-171), so dropping one of those tags now fails a test. What is left is the end-to-end CLI path: no out-mode test feeds a real refusal to `maskForClipboard` and checks exit 3 and the fixed message.

2. **No test for a copied text file through `--clipboard-out`.** The routing at Runner.swift:810 and 827 and the `.text` kind at Pipeline.swift:642-654 are unexercised by the out-mode suite, so Correctness risk 1 has no pin.

3. **No test for a copy landing between `startCount` and the bracket.** `FakeClipboard.copyAfterTheBracket` models the window after the bracket (Tests/CheapshotCLITests/ClipboardTests.swift:31-37), and `onRead` in `readFileURLs` fires inside the bracket (ClipboardTests.swift:66-70), so the window between Runner.swift:771 and Runner.swift:789 is untested.

4. **No test for the load-again failure path.** The fixed message at Runner.swift:888-889 (the copied file cannot be decoded a second time, for example because it was deleted after the read) has no fixture.

5. **No test that no copied path reaches stdout or stderr on any out-mode failure.** The read mode pins it in two tests: no path on stdout in Tests/CheapshotCLITests/ClipboardModeTests.swift:109-119 (:118), and no path on stderr in `testCopiedFileThatIsGoneExits1WithoutItsPath` (:268-274, assertion at :273); ClipboardOutTests has no equivalent, so a message that started naming the path would not turn red.

6. **No blank copied PDF with `--clipboard-out`.** Runner.swift:822-824 sets the blank failure; the read mode tests it (ClipboardModeTests.swift:210-217), the out mode does not, so nothing asserts the clipboard is untouched on that path.

7. **No banded (tall) image through `--clipboard-out`.** The banded mask path (Masker.swift:910-927) is the one that differs most from `mask`'s single-phase loop, and the out-mode suite's fixtures default to 400 px tall (ClipboardOutTests.swift:34).

8. **No test for the failed-write end state.** ClipboardOutTests.swift:270-277 checks the message; nothing asserts the clipboard is empty afterwards, though `FakeClipboard.replace` clears before returning false (ClipboardTests.swift:73-84). The message promises the original is gone.

9. **No test at the exact floor.** ClipboardOutTests.swift:349-355 uses 0.6, so the boundary at Options.swift:349-350 (0.3 exactly is accepted, below is refused) is unpinned.

10. **No test that `clipboard_out` is absent from a failed run's JSON.** ClipboardOutTests.swift:159-169 checks only that `error` is present.

## Follow-ups

1. **Route a copied text file through the dispatcher.** Either call `Pipeline.read(path:)` (which handles `.text`) instead of the PDF-or-image branch at Runner.swift:810, or refuse text names with a message that says text files are not read from the clipboard. This closes Correctness risk 1 and Test gap 2.

2. **Make the kind required, and add one end-to-end refusal test.** The Core tests now pin the blank, thin and max-rounds tags (Test gap 1). Consider dropping the default on `Failure.init` (Masker.swift:48) so a new refusal cannot silently become `.error`, and add one out-mode test that drives a real refusal through `--clipboard-out` to exit 3. This closes Correctness risk 6 and Test gap 1.

3. **Reuse the read's decoded image instead of re-loading the file.** Have `Pipeline.readImage(path:)` hand back the `CGImage`, or load once in `runClipboard` and pass it to both the read and the mask (Runner.swift:827, 836-839). That removes the disk re-read, the second decode and the file-changed mismatch. This closes Correctness risk 2.

4. **Take `startCount` after the bracket closes, or word the refusal for both windows.** Moving it to after Runner.swift:794 keeps the image-read coverage (the image read follows the bracket) and stops the false refusal at Runner.swift:771, 789, 919. If it stays where it is, the message should say a copy may have landed before the read started. This closes Correctness risk 3 and Test gap 3.

5. **Document the guard-to-write window.** Add one line to the help and the changelog that a copy landing between the final check and the write can be lost (Runner.swift:919-923; Clipboard.swift:102-108). This closes Correctness risk 4 without pretending it can be fixed.

6. **Decide whether a refused write should still print the redacted text.** The read succeeded before the mask or the guard refused, but stdout stays empty (Runner.swift:876-930; ClipboardOutTests.swift:181 asserts empty stdout). Printing the text would keep the useful half of a failed run; if the contract stays "a failed run prints only the error", say so in the help.

7. **Say which read the JSON reports.** Document that `redactions` describes the text read, not the painted boxes, or add the masker's box count to `entryOut` (Runner.swift:878, 905; Masker.swift:894-901). This closes Correctness risk 5.

8. **Align the help's exit 3 wording with the other refusals.** Output.swift:96-97 names a blank screenshot and the mask finding new text; the thin refusal (Masker.swift:889) and the blank first-read and re-read refusals (Masker.swift:832, 836) also exit 3, and none of them is a blank screenshot. Correctness risk 7.

9. **Decide whether to strip the PDF page markers from the clipboard text.** The written text is exactly the printed text, `--- page N ---` headers included (Runner.swift:820-821, 908), which the test pins (ClipboardOutTests.swift:124-140). For a paste into a document the markers may be noise; if they are stripped, the test and the changelog need to say so.

10. **Fill the small test gaps above:** the deleted-file load path (Test gap 4), the no-path assertion (Test gap 5), a blank PDF (Test gap 6), a banded image (Test gap 7), the failed-write end state (Test gap 8), the floor boundary (Test gap 9) and the absent `clipboard_out` key (Test gap 10).

## Verdict

sound with follow-ups

The write happens only after the read succeeded, was not blank, the mask was proven safe, the JSON was built and the change count did not move; every refusal leaves the clipboard alone, and the one failure that does not, a failed replace, says the original is gone. The masked image goes through the same masker as `cheapshot mask` (Runner.swift:892; Masker.swift:860-927) and its PNG drops the metadata chunks (Masker.swift:975-987), so the clipboard write cannot paint less than `mask` does and cannot carry EXIF metadata back. The type map is complete for the kinds the feature claims (image and PDF) and has a documented hole for copied text files. The `Masker.swift` change is a minimal, behaviour-neutral exit-code seam. None of the risks is a redaction hole or a case where the clipboard is overwritten against the user's last copy, apart from the microsecond window in risk 4, which no API can close.
