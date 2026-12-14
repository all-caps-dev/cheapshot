# Review: PR #291, MCP cheapshot_ocr: make the explicit-paths PDF page cap fail closed (CHE-782)

Advisory review of merged PR #291, commit 63d4e04b. Read-only: no file outside this doc changed. The commit changes `mcp/src/server.ts`, adds seven tests to `mcp/test/server.test.ts`, and updates `mcp/README.md` and `CHANGELOG.md`. No Swift source changed and no redaction or masking code changed.

## Summary

The commit makes the 20-page PDF cap fail closed for an explicit `paths` PDF. Before it, when the one-page probe (`cheapshot --json --all-rules --no-text-files --no-ledger --pages 1-1 <path>`) printed no JSON, the cap check was skipped and the whole PDF was read; a probe entry with no `source.pages` also passed the cap. The change:

- `probe()` (server.ts:149) now returns the probe's stderr and each result's `error` line (server.ts:159), and returns `found: undefined` when the probe printed no JSON (server.ts:152).
- `overCap()` (server.ts:182) refuses an entry with no page count (server.ts:186-188) instead of passing it, keeps the binary's own error line when the entry has one, and adds the pages hint only when `rangeCanHelp` says a range can get past the error (server.ts:171-173).
- The explicit-path branch now requires a probe answer with exactly one entry and refuses the whole call otherwise (server.ts:302-308). The newest branch now carries the probe's stderr on its refusal (server.ts:290-292).
- `noPageCount()` (server.ts:177) builds the refusal with the probe's stderr.

The change only widens what is refused; it never widens what is read. A PDF that main read whole because the probe gave no page count is now refused, and a caller retries with `pages`, which skips the probe. It touches no redaction code: the new refusal text is the binary's own error line, which main already showed through `textOf` (server.ts:112), so no JSON `error` line that was masked on main is now shown unmasked. The stderr half holds too: `noPageCount()` (server.ts:177) adds the probe's stderr to the refusal, but main already returned the binary's stderr whenever a full read exited 2 or printed no JSON (`runTool`, server.ts:134). On the parent commit an explicit-path probe that printed no JSON fell through (`found ?? []`) to that full read of the same PDF, so its stderr already reached the model through :134. The new refusal's stderr comes from the same binary on the same file with `--pages 1-1` added, so it opens no new path for unmasked text.

The README (mcp/README.md:43) and CHANGELOG (CHANGELOG.md:38) describe the new behavior correctly: an explicit PDF with no probe JSON or no page count is refused, a failed entry keeps the binary's error, one uncountable PDF refuses the whole call, and images are not probed.

I read each added test against the code at 63d4e04b. I did not run the MCP suite in this worktree because its `node_modules` is not present; the commit message records `cd mcp && npm test` green.

## Findings

1. `mcp/src/server.ts:292`. The newest-branch refusal names every picked PDF, not only the ones the probe left uncounted. `noPageCount(pdfs.join(", "), stderr)` runs when `found.length !== pdfs.length`, so a probe that answered for one of two picked PDFs produces "cheapshot printed no page count for a.pdf, b.pdf" even though one of them was counted. Input: a `newest` folder holding `a.pdf` and `b.pdf` where the probe returns one entry, which the existing test at mcp/test/server.test.ts:360 builds. The call is still refused, so no PDF is read uncapped; the defect is that the model cannot tell which PDF to pass alone with `pages`, so it may retry the wrong one. Severity: low.

2. `mcp/src/server.ts:308`, and the same shape at `mcp/src/server.ts:292`. The probe answer's length is checked, but not that each entry belongs to the path it was asked about. At :308, `found.length !== 1` accepts any single entry, so a probe that answered for another file with a page count under the cap would pass the cap for the requested PDF. Input: a probe returning `[{file: "/tmp/other.pdf", pages: 3}]` for a 50-page `/tmp/big.pdf`; `found.length === 1` holds, `overCap` sees 3, and all 50 pages are read. At :292, `found.length === pdfs.length` accepts duplicate entries, so a duplicate of a small PDF could satisfy the cap for a large one. The real binary sets each entry's `file` to its input (a PDF entry at Sources/CheapshotCLI/Runner.swift:797 through `pdfEntry`, :870-871; a failed input at :766, :783 and :788), so neither can happen with today's binary; this is a defensive gap, not a live fail-open. Severity: low.

3. `mcp/src/server.ts:171-173`. `rangeCanHelp` adds the pages hint only when the error matches `/\bpage \d|media box/i`. An error that names a page without a digit gets no hint even though a range could still get past it. Input: a probe entry with `error: "cannot read page of report.pdf"` and no page count; the refusal reads "report.pdf: cannot read page of report.pdf" with no "pass that PDF alone with pages" advice. The current binary's page errors carry a digit ("cannot read page 1 of <name>", Sources/CheapshotCore/PDF/PDFSource.swift:93; "page <n> has a media box ...", Sources/CheapshotCore/PDF/PDFSource.swift:132), so the hint appears wherever a range can help today. Severity: low.

No fail-open finding. Every path that could read a PDF over the cap without a range now needs a probe entry with a page count, and every way the probe can fail to give one is refused: no JSON (server.ts:308 and :292), zero or several entries (:308), no page count on the entry (server.ts:186-188), or more or fewer entries than picked PDFs (:292).

## Test coverage

The commit adds seven tests to mcp/test/server.test.ts and changes no existing test:

- `:516` an explicit pdf whose page probe prints no JSON is refused, and the argv log proves the full read never ran.
- `:536` a probed pdf entry with no pages value is refused, with the same argv-log proof.
- `:557` a missing explicit pdf is refused with the binary's own error line and no pages hint.
- `:577` a pdf whose page 1 fails in the probe is refused with the pages hint.
- `:592` a pdf probe with no JSON keeps the probe's stderr on the refusal.
- `:607` a newest PDF whose probed entry has no pages value is refused.
- `:628` an explicit image path is read without a page probe, a regression guard for the unchanged image path.

Read against the parent commit, not run there: at `:516` and `:592` a probe with no JSON skipped the cap check, and at `:536` and `:607` `overCap` passed an entry with no page count, so the full read ran and the refusal or argv-log assertions would not hold; at `:577` the refusal and its pages hint would not appear. `:557` may pass on the parent too, since main already returned the binary's error line through `textOf`. The seventh passes on both trees, as a guard should.

Changed branches no test covers:

- The empty error string branch at `mcp/src/server.ts:159` (`r.error.trim() !== ""`). The commit message says an empty error string counts as none, but no test sets `error: ""`; the fall-through to "no page count for <path>" plus the hint at server.ts:187 is untested for that input.
- The newest branch's stderr on a refusal at `mcp/src/server.ts:292`. The stderr test at :592 covers explicit paths only, so `noPageCount(pdfs.join(", "), stderr)` never runs with a non-empty stderr in a test.
- `rangeCanHelp`'s `media box` alternative at `mcp/src/server.ts:172`. Only the "page 1" shape is tested at :577.
- The explicit-path arm `found.length !== 1` at `mcp/src/server.ts:308` when the probe does print JSON. The tests at :516 and :592 reach it only through `found === undefined`; no test gives an explicit PDF a probe answer with zero entries (`results: []`) or two, so the length check itself never fails in a test.
- The short-answer refusal at `mcp/src/server.ts:292` is covered by the existing test at :360, but only for fewer entries, not for a duplicate or extra entry.

## Verdict

Keep the commit. It closes the size gap the CHE-753 docs check found: an explicit PDF whose page count cannot be proved is now refused rather than read whole, matching the newest branch. The README and CHANGELOG match the code, and six of the seven tests pin the new refusals (the seventh guards the unchanged image path); by reading, at least five of the six would fail on the parent commit. The three findings are low and none is a live fail-open on the current binary: one misleading refusal that names PDFs the probe did count, one defensive gap where a probe entry's identity is not checked, and one hint heuristic that misses a page-naming error with no digit.
