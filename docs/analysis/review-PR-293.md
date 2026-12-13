# Advisory review: PR #293, MCP newest probe and non-PDF inputs (CHE-735)

Reviewed commit: `bb99019669fa2581c90a2324e4ba02bd79c74980`, "CHE-735: MCP newest probe passes --pages 1-1 to non-PDF inputs (#293)", 2026-12-11. Advisory only: this review ships nothing. Line numbers hold at `bb990196` unless a citation says otherwise. Later commits moved the files: CHE-782 (#291, `63d4e04b`) made the explicit-path probe fail closed and rewrote the last sentence of `mcp/README.md:43`, so that sentence reads differently on current main. CHE-813 (#326, `fce6e3da`) also moved the newest branch in `mcp/src/server.ts` and `Runner.newest`, added a regular-file filter to both picks, and made a `pages` call with `newest` refuse in the server when any pick is not a PDF.

## Summary

The commit changes no source file. It rewrites one paragraph in `mcp/README.md:43` and adds one test at `mcp/test/server.test.ts:318-336`, "an all-image selection makes one call with no probe".

The behaviour the paragraph describes and the test pins already landed in #286 (`53c6b837`): the newest branch resolves the selection to explicit paths, probes only the picked PDFs (`mcp/src/server.ts:259-266`), and builds the read argv from those paths (`mcp/src/server.ts:267`), so an all-image selection makes one read call and no probe. The new test closes a gap: the existing CHE-812 test (`mcp/test/server.test.ts:302-316`) covered a one-file png-newest folder, not a multi-file all-image selection. The new test asserts the exact single argv, so a probe returning would add a log line and fail it, and a stray `--pages` on the read would fail the argv match.

No code defect was found. The README paragraph has one small accuracy nit about an edge state, listed below.

## Findings

1. **`mcp/README.md:43` says "the server makes one read call" for an all-image newest selection; an older binary gets more (nit, docs).** `runCheapshot` reruns a read when the binary exits 2 with `cheapshot: unknown option <flag>` for a droppable flag (`mcp/src/run.ts:30-36`; the droppable flags are `--all-rules`, `--no-text-files`, `--via` and `--session`, `mcp/src/run.ts:76`). Input or state: an all-image `newest` selection against a cheapshot binary from before CHE-230 (no `--session`) or CHE-94 (no `--via`). Each refused flag is dropped once and the read runs again (`mcp/src/run.ts:27-36`), one extra call per refused flag. The existing test `mcp/test/server.test.ts:706-721` shows that two-call argv for explicit paths. The probe command quoted earlier in the same line is also the current-binary form: on a binary from before 0.6.5 the probe drops `--all-rules` and runs again. Nothing fails: the read succeeds once every refused flag is dropped, one extra call per refused flag, so a binary from before both CHE-94 and CHE-230 logs three read calls. A reader debugging an old binary can mistake the extra calls for a probe. Suggested wording: "one read call on a current binary; an older binary that refuses `--via`, `--session`, `--all-rules` or `--no-text-files` gets one extra call per refused flag, as any read does."

2. **No code finding.** The commit touches no source file, and the guard it documents, `if (pdfs.length > 0)` at `mcp/src/server.ts:260`, is correct for every input the schema allows: an empty folder errors before the probe (`mcp/src/server.ts:257`), a picked PDF is probed and capped (`mcp/src/server.ts:262-265`), and a picked non-PDF is never sent `--pages` (`mcp/src/server.ts:267`). The real binary refuses `--pages` with any non-PDF input at `Sources/CheapshotCLI/Runner.swift:752-755`, and that refusal is what the new test keeps the server away from.

## Test coverage

Tests added: one, `mcp/test/server.test.ts:320-336` (comment at `mcp/test/server.test.ts:318-319`), CHE-735. It builds a `newest` folder with `shot.png` newest, `older.jpg` next and `report.pdf` oldest, asks for `count: 2`, and asserts a single call and its exact argv. It fails if the server probes the selection (an extra log line) or sends `--pages` on the read (argv mismatch). It cannot fail on the binary's refusal itself, because the fake answers this read (no PDF in it) with the image result and never models the `--pages` refusal (`mcp/test/fake-bin/cheapshot:153-159`); the refusal lives in the real binary (`Sources/CheapshotCLI/Runner.swift:752-755`). The argv assertion is what pins the rule.

Tests changed: none.

Coverage of the claims in `mcp/README.md:43` at this commit:

- No picked PDF, no probe, one read: `mcp/test/server.test.ts:320-336` (multi-file) and `mcp/test/server.test.ts:302-316` (one-file png-newest).
- Probe only the picked PDFs: `mcp/test/server.test.ts:339-358` (mixed selection) and `mcp/test/server.test.ts:360-380` (two PDFs share one probe; a short answer is refused).
- Probe argv `--json --all-rules --no-text-files --no-ledger --pages 1-1`: `mcp/test/server.test.ts:291`, `:350`, `:374`.
- Empty folder and `picked.length === 0`: `mcp/test/server.test.ts:382-398`.
- Old-binary retry: `mcp/test/server.test.ts:706-721`, explicit path only, not a newest selection.

Changed branch no test covers: none, because the commit changes no source file. The one claim without a test is the README's "one read call" for a newest selection on an old binary (finding 1): the retry is covered, but not from the newest branch.

## Verdict

Accept as is. No code defect: the commit is documentation plus a regression pin for behaviour that already shipped in #286, and the new test is sound and worth keeping. The one README nit is low severity: the "one read call" wording ignores the extra call per refused flag that an older binary gets. An optional one-line wording fix would close it; no follow-up card is needed for the code. Separately, one sentence in `mcp/README.md:43` is stale on current main since CHE-813 (`fce6e3da`): "A call that passes `pages` with `newest` still reaches the binary as `--newest`" no longer holds, because the server now picks the files and refuses a non-PDF pick itself; that sentence was accurate at `bb990196`, so it is not a defect in this PR.
