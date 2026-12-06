# cheapshot-mcp README against the tool code (CHE-564)

Read-only docs check at origin/main 6f0ac742 (no reviewed commit; the review pass on 2026-12-06 checked every claim against the current tree origin/main 6f0ac742). Compared `mcp/README.md` (61 lines) with `mcp/src/server.ts` (319 lines) and `mcp/src/args.ts` (153 lines). No source, test or doc file was changed; this file is the only output.

## Summary

The README's main user contract holds against the code. The raw opt-in gate (exact value `1`) matches args.ts:31-42. The 20-page cap matches args.ts:5 and args.ts:110-118. The empty-read and raised-floor rules match server.ts:56-79. The ledger fallback from `saved_real`/`percent_real` to `saved`/`percent` matches server.ts:265-273. The claim that the server never passes `--rules` holds across args.ts:104-153. The pinned `0.1.4` in README:16 matches mcp/package.json:3, and server.ts:17-19 reports that version in the handshake.

The gaps fall in two groups. First, the README omits internals that change observable behaviour: the `--all-rules` flag on every read, a per-process `--session` id, the page-count probe, symlink PDF detection, the leading-dash path guard, the output cap, and the older-binary flag retry. Second, several sentences are unconditional where the code only guarantees them on a current binary: the `--via mcp` tag, `by_mode` rows, and `by_session` rows. The lists below record 13 omissions and 9 claims checked. Review pass: claims 8 and 9 do not hold (the binary sorts the modes and its defaults match the README), claims 2 and 7 are minor wording points, and claim 6 (the explicit-path probe failing open) is the one concrete code gap.

## Code the README omits

1. **`--all-rules` on every OCR and video read.** `ocrArgs` and `videoArgs` always push `ALL_RULES` (args.ts:48, args.ts:108, args.ts:138), and the probe passes it too (server.ts:5, server.ts:127). Consequence: presets and switches in `rules.json` never apply to what the MCP server reads. The Environment section says nothing about this. Cite: mcp/README.md:43-47; mcp/src/args.ts:44-48.

2. **A `--session` tag with a UUID minted once per server process.** `SESSION_ID` is `randomUUID()` at module load (args.ts:73-75) and every OCR and video read carries `--session <id>` (args.ts:75, args.ts:108, args.ts:138). The README documents `by_session` rows (README:29) but never says the server tags reads itself, or that one id covers every conversation a long-lived host runs (args.ts:67-72). Cite: mcp/README.md:29; mcp/src/args.ts:67-75.

3. **The page-count probe.** Before a full read, the server runs `--pages 1-1 --no-ledger` (server.ts:126-137) and refuses a PDF over the cap (server.ts:139-142). The README describes the cap (README:35) but not the extra run, or that the probe writes no ledger line. Cite: mcp/README.md:35; mcp/src/server.ts:126-142.

4. **Symlink PDF detection.** A path is judged a PDF by its realpath target, so `shot.png` pointing at `big.pdf` is capped as a PDF (server.ts:8-12, server.ts:198-204). README:27 says only "Images and PDFs only" (the png, jpg, jpeg, webp, gif or pdf list is the schema description at server.ts:169) and never mentions links. Cite: mcp/README.md:27; mcp/src/server.ts:8-12.

5. **`newest` resolved to explicit paths.** A `newest` selection is probed first, then the real run reads the probed paths (server.ts:187-195), so the run reads exactly what the probe saw. README:27 presents `newest` as a direct input. Cite: mcp/README.md:27; mcp/src/server.ts:187-195.

6. **Input guards.** Any path or `path` starting with "-" is refused (args.ts:91-93, args.ts:124, args.ts:137), and `newest.dir` must start with "/" (args.ts:95-102). README:27 states that paths are absolute, but it never says a leading "-" is refused, and never says the absolute check is enforced only for `newest.dir`. Cite: mcp/README.md:27; mcp/src/args.ts:91-102.

7. **Error shaping by exit code.** Exit 2 or non-JSON stdout becomes an error carrying stderr; exit 1 keeps the payload and sets `isError` (server.ts:101-120). README:35 covers only the timeout error. Cite: mcp/README.md:35; mcp/src/server.ts:101-120.

8. **The 64 MB output cap.** A run whose output passes 64 MB is stopped and returned as an error; server.ts:111-112 is the path that surfaces it (the cap is run.ts:10; the stop and the exit-1 message are run.ts:166 and run.ts:208). README:35 lists the 10-minute timeout but not this limit. Cite: mcp/README.md:35; mcp/src/server.ts:111-112.

9. **The older-binary flag retry.** When a binary rejects `--all-rules`, `--no-text-files`, `--via` or `--session` with exit 2, the server re-runs the read without it, dropping each flag at most once (run.ts:23-36, `DROPPABLE` at run.ts:76; the reasons are in the args.ts:44-72 comments). README:45-46 discusses binary versions only for `CHEAPSHOT_RULES`. Cite: mcp/README.md:45-46; mcp/src/args.ts:44-72.

10. **Session id escaping beyond JSON.** `quoteSessionId` JSON-quotes an id and then escapes C1 controls, U+2028 and U+2029, format characters, and astral characters as surrogate pairs (server.ts:144-154). README:29 says only "id JSON-quoted". Cite: mcp/README.md:29; mcp/src/server.ts:144-154.

11. **The ledger text templates.** The headline sentence is `cheapshot saved N tokens (P%) over R runs and I inputs, W.` (server.ts:273), with mode rows at server.ts:279-281 and session rows at server.ts:293-294. README:29 lists the fields but not the wording or layout. Cite: mcp/README.md:29; mcp/src/server.ts:273-294.

12. **The video ffmpeg requirement.** The tool description says the video tool needs ffmpeg on PATH (server.ts:217). The README's video row does not mention it. Cite: mcp/README.md:28; mcp/src/server.ts:217.

13. **The ledger resource error shape.** On failure the resource returns JSON `{error: ...}` with the same mime type (server.ts:309-312). README:31 says only that the resource returns the summary as JSON. Cite: mcp/README.md:31; mcp/src/server.ts:309-312.

## README claims the code does not back

1. **"Every `cheapshot_ocr` and `cheapshot_video` read is tagged `--via mcp`" (README:29).** A binary from before `--via` rejects the flag, and the server drops it (args.ts:59-65), so that read's ledger line is untagged. Cite: mcp/README.md:29; mcp/src/args.ts:59-65.

2. **"With `by_mode`, one extra text line per mode and a `modes` array" (README:29; minor, older binaries only).** A binary that ignores `--by-mode` prints no `modes`, and the server then adds no mode lines (server.ts:274-282). So `by_mode` can add nothing. Cite: mcp/README.md:29; mcp/src/server.ts:274-282.

3. **"With `by_session`, a `by session:` line, one row per session" (README:29).** A binary from before `--by-session` exits 2 on the unknown flag, and the server returns an error result with stderr (server.ts:283-289, server.ts:255-256). So `by_session` can fail the call instead of adding a line. Cite: mcp/README.md:29; mcp/src/server.ts:283-289.

4. **`paths` are "absolute" (README:27).** The server only refuses a leading "-" (args.ts:119-125); a relative path is passed to the binary unchanged. Cite: mcp/README.md:27; mcp/src/args.ts:119-125.

5. **"One of `paths` or `newest`" (README:27).** Both are optional in the schema and the combination is not refused; when both are given, `newest` is ignored and the paths are read (server.ts:187, args.ts:106-107). Only "neither" is an error. Cite: mcp/README.md:27; mcp/src/server.ts:187.

6. **"the tool refuses to dump the whole document" (README:35).** For explicit paths the refusal depends on the probe printing JSON; if it does not, the cap loop is skipped and the real run is attempted (server.ts:202-203). A `newest` selection does fail closed (server.ts:192). Cite: mcp/README.md:35; mcp/src/server.ts:202-203.

7. **The ledger returns text and `structuredContent` (README:29; minor).** On a nonzero exit or non-JSON stdout the result is an error with no `structuredContent` (server.ts:255-256). The README describes the success shape, so this is a note, not a contradiction. Cite: mcp/README.md:29; mcp/src/server.ts:255-256.

8. **`by_mode` splits "biggest saving first" (README:33). Does not hold as a gap.** The server does not sort; it prints the payload's `modes` order (server.ts:277-282), and the binary sorts the modes by saving, largest first (`Sources/CheapshotPortable/Ledger/Ledger.swift:436`), so the README is backed. Cite: mcp/README.md:33; mcp/src/server.ts:277-282.

9. **The documented defaults (`min_confidence` 0.3, `newest.count` 1, `scene` 0.25, `max_frames` 200, `dedupe` 0.90; README:27-28).** The server sends no value when an argument is omitted (server.ts:172, server.ts:175, server.ts:220-222; args.ts:110, args.ts:130, args.ts:140-142), so each default is the binary's, not this server's. Does not hold as a gap: the binary's defaults are exactly these (`Sources/CheapshotCLI/Options.swift:31-32` for 0.3, 0.25, 200 and 0.90; `--newest` count 1 at Options.swift:293). The only risk is future drift, a nit. Cite: mcp/README.md:27-28; mcp/src/server.ts:172-175.

## Follow-ups

1. Environment section: add `--all-rules` and say presets and switches in `rules.json` never apply to MCP reads.
2. Document the session tag: one UUID per server process, shared by every conversation under a long-lived host. Consider accepting a host-supplied session id if the SDK exposes one.
3. Qualify the `--via mcp` sentence: a binary that knows `--via` tags the line; older ones write untagged lines.
4. Qualify `by_mode` and `by_session` for older binaries, including that `by_session` errors on a binary without the flag.
5. State that `paths` and `newest` are not exclusive, that `paths` wins, and that only `newest.dir` is required to be absolute. Consider enforcing absolute paths in args.ts instead.
6. Add the probe and the symlink rule to the PDF paragraph.
7. Document the 64 MB output cap beside the 10-minute timeout.
8. Add ffmpeg to the video row.
9. Close the explicit-path probe gap: fail the run when a probe prints no JSON, or state that the cap is best effort.
10. Note the `{error: ...}` shape for the ledger resource and the missing `structuredContent` on ledger errors.
