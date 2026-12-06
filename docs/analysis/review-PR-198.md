# Advisory review: PR #198 (cb45f325)

Commit: `cb45f3258b33121a2e40c232dcb8a28772cf9b89`, "MarkupDecode: linear-time unclosed markup and RTF bookmark-split keys (CHE-289, CHE-288)", merged. Advisory only; nothing here ships. Claude files any real finding as its own card.

Scope read: the full commit diff, `Sources/CheapshotPortable/Redaction/MarkupDecode.swift`, the frozen oracle `Tests/CheapshotPortableTests/Frozen/MarkupDecodeMainE59E3E2.swift`, `Tests/CheapshotPortableTests/MarkupDecodeTests.swift`, `Tests/CheapshotPortableTests/MarkupDecodeDifferentialTests.swift`, the floors and the CHANGELOG. No tests were run for this review. Line numbers are for `cb45f325` unless a later tree is named.

## Summary

The PR makes two changes and folds in review follow-ups.

- CHE-289 makes the decoded markup views linear in the size of an unclosed opener. `renderedText` now finds each `-->`/`--!>` once through a `Finder` cache (`MarkupDecode.swift:199`), finds a tag end through a `TagScanner` that remembers positions and quote states that reached end of file (`MarkupDecode.swift:222`), and limits the RTF fallback group scan to its 256-character window (`MarkupDecode.swift:590`, called at `MarkupDecode.swift:448`).
- CHE-288 adds a third RTF reader view. `rtfView` reports bookmark mark ordinals (`MarkupDecode.swift:409`), and `bookmarkReaderView` moves each bookmark anchor's text after the body so a key split by a Word bookmark reads whole (`MarkupDecode.swift:624`). The aligner `alignMasked` maps the separated view's boundaries onto the joined, already-redacted view (`MarkupDecode.swift:683`). The redactor runs the pair after the separated and joined passes and keeps the most masked result (`MarkupDecode.swift:773`, reader at `MarkupDecode.swift:809`).
- Review follow-ups in the same commit: a decoded paragraph separator stays a mark and is counted (`MarkupDecode.swift:429` through `MarkupDecode.swift:433`), and Word comment anchors `\atrfstart`/`\atrfend` are treated as bookmarks (`MarkupDecode.swift:573`).

The safety argument is structural: the two base views are pinned equal to frozen main (`MarkupDecodeDifferentialTests.swift:56`, `MarkupDecodeDifferentialTests.swift:67`), and the reader view is built only on text that already carries every earlier mask, then only adds masks. On uncertainty it returns nil and the caller keeps the old views. I found no case where the change masks or redacts less than main.

## Correctness risks

1. A bookmark-split key is still skipped whenever the marks cannot be placed. `bookmarkReaderView` returns nil when the mark count does not match (`MarkupDecode.swift:634`), when `alignMasked` cannot line the views up (`MarkupDecode.swift:640`), or when no bookmark has both marks placed (`MarkupDecode.swift:646`). This falls back to the old views, so it is never worse than main (not fail-closed: the split key still shows), but the CHE-288 fix silently does not apply for that file. A failed alignment or a mark-count mismatch disables the reader view for every bookmark in the file, while a mark that a mask swallowed skips only its own bookmark (`:646`). This is the largest residual gap, and the skip paths are not asserted directly by a test (see test gap 1).

2. `alignMasked` is a heuristic, not a proof. It accepts an alignment when a short window after each mask is found again (`MarkupDecode.swift:703` through `MarkupDecode.swift:719`), and the widened-mask branch at `MarkupDecode.swift:699` accepts a mask that an earlier view already held. A wrong-but-accepted alignment moves a bookmark's text region to the wrong place, so a split key may not be joined (mask less than the ideal view). It cannot unmask: the base is `joinedMasked` or the masked separated text, and `copy` at `MarkupDecode.swift:652` copies base contiguously into body and aside, so every base character survives exactly once. The cost is a missed CHE-288 catch, never a regression against main.

3. The redactor replaces `output` with the reader view (`MarkupDecode.swift:809` through `MarkupDecode.swift:819`). The replacement is safe only because the base carries `joinedMasked` or the masked separated text (`MarkupDecode.swift:636` through `MarkupDecode.swift:644`) and `copy` preserves it. If a future change makes `alignMasked` drop or rewrite base characters, this becomes a real un-mask. Worth keeping as the invariant to check on any later edit.

4. `opensBookmark` skips only CR and LF after `{\*`, not a space (`MarkupDecode.swift:574` through `MarkupDecode.swift:579`), so `{\* \bkmkstart ...}` is not recognized. This matches `opensDestination`'s existing newline-only skip, and Word writes no space there, so the risk is low. A near-miss word such as `\bkmkstartx` is correctly rejected by the exact word check at `MarkupDecode.swift:583`.

5. An unclosed bookmark group is never recorded: `openBookmark` is set at `MarkupDecode.swift:455` and only cleared and appended on a close at `MarkupDecode.swift:460` through `MarkupDecode.swift:462`. A key split by an unclosed bookmark is therefore not joined. Low, because Word closes its bookmarks.

6. `TagScanner` correctness rests on the invariant that a passed (position, state) is never re-scanned with a different outcome, and on the force-unwrap at `MarkupDecode.swift:261`. The differential test pins the two views to frozen main for the fuzzed inputs, and I found no divergence in the commit. This is the part that would need the most care if the differential test is ever removed or the memo is extended.

7. Performance. `TagScanner` allocates one byte per scalar only after a scan reaches end (`MarkupDecode.swift:254` through `MarkupDecode.swift:266`), and the replay is bounded by the four (position, state) pairs, so it is linear. `alignMasked` advances its search monotonically per mask run, so it is linear in practice. No timing test covers `bookmarkReaderView` or `alignMasked` on a large RTF with many bookmarks; the existing 3 s bound at `MarkupDecodeTests.swift:301` covers only the markup and RTF views.

## Test gaps

1. The reader-view skip paths are not asserted directly. The end-to-end RTF tests (`MarkupDecodeTests.swift:382` and `:349`) pin that keys still end up masked, and no test calls `bookmarkReaderView` itself. `testAlignMaskedPlacesBoundaries` (`MarkupDecodeTests.swift:406`) exercises `alignMasked` returning nil for boundaries inside a mask, but nothing exercises `bookmarkReaderView` with a bookmark whose open or close mark maps to nil (`MarkupDecode.swift:646`), or the `at.count == marks` guard (`MarkupDecode.swift:634`). The widened-mask test (`MarkupDecodeTests.swift:431`) tests the aligner, not the reader view.

2. There is no differential test for `redactMarkup` output on RTF with bookmarks. The differential compares only `renderedText` and `rtfText` (`MarkupDecodeDifferentialTests.swift:56`, `MarkupDecodeDifferentialTests.swift:67`). The reader view is new and is pinned only by specific cases (`MarkupDecodeTests.swift:349` through `MarkupDecodeTests.swift:404`). A fuzz asserting the final output never masks less than main would catch a future regression.

3. The fuzz vocabulary has no piece that decodes to U+2029, the paragraph separator (`MarkupDecodeDifferentialTests.swift:49` through `MarkupDecodeDifferentialTests.swift:55`), so the new mark-counting path for a decoded paragraph separator (`MarkupDecode.swift:429` through `MarkupDecode.swift:433`) is covered only by the specific test at `MarkupDecodeTests.swift:367`, not by fuzz.

4. No test covers an unclosed or nested bookmark group (`MarkupDecode.swift:455`, `MarkupDecode.swift:460` through `MarkupDecode.swift:462`).

5. No test covers `opensBookmark` with a space after `\*` or a near-miss word (`MarkupDecode.swift:574` through `MarkupDecode.swift:583`).

6. The 16-character tail heuristic (`MarkupDecode.swift:703` through `MarkupDecode.swift:719`) has limited adversarial coverage. The PEM case in `testAlignMaskedPlacesBoundaries` (`MarkupDecodeTests.swift:406`) is the only one for a tail that also occurs inside the masked stretch; a tail that appears both inside the mask and later, or a mask that ends the text, would strengthen it.

7. No scale or timing test for `bookmarkReaderView` or `alignMasked` on a large RTF with many bookmarks. The linear-time tests (`MarkupDecodeTests.swift:305` through `MarkupDecodeTests.swift:343`) cover only the markup and RTF views.

## Follow-ups

1. Add a reader-view fuzz or differential over RTF with bookmarks, asserting the final `redactMarkup` output never masks less than main and that every earlier mask survives. The CHE-434 pattern ("N masked less than main, 0 after") is the right model.

2. Add tests for the skip paths: a bookmark mark that falls inside a mask, an `at.count != marks` file, and an unclosed or nested bookmark group.

3. If Word ever writes `{\* \bkmkstart`, widen `opensBookmark` and `opensDestination` to skip a space after `\*`, with a test. Otherwise document the limitation.

4. Decide whether an unclosed bookmark group should be joined; if not, say so in the `bookmarkReaderView` doc comment next to the fail-closed note at `MarkupDecode.swift:621`.

5. The commit message records intermediate floor steps (34 to 37, then 37 to 42), while `scripts/test-floors/redaction/MarkupDecodeTests` ends at 44 in the commit. Documentation drift only; the merged history cannot be edited.

6. The two cases named as not covered in the CHANGELOG at `CHANGELOG.md:36` (a formatting group inside a footnote, and a comment that ends inside a key) are tracked as CHE-488 and CHE-489 and fixed in #216. Confirm that linkage; no action in this PR.

7. Keep the differential test. It is the guard for the `TagScanner` memo and the two base views; if it is ever removed, add a property test for the memo first.

## Verdict

sound with follow-ups.

No case found where the change masks or redacts less than main. The two base views are pinned equal to frozen main, the reader view is built on already-masked text and only adds masks, and every uncertain placement falls back to the old views (no worse than main). The follow-ups are test coverage for the skip paths, a reader-view differential, and small documentation and edge-case notes. None of them is a correctness defect that blocks the merge.
