# MCP tool inventory: tools, arguments and the tests that cover them (CHE-602)

Date: 2026-12-06 (UTC 2026-12-06T17:31Z).
Tree: built on origin/main `f9e4fb7c`; every citation checked against the current tree origin/main `e5a2ec19` (an inventory, so there is no reviewed commit). Between the two, `mcp/src` and the four `mcp/test/*.test.ts` files did not change; only `mcp/test/fake-bin/cheapshot` gained a `FAKE_ENV_LOG` knob (#231). Advisory and read-only: no file under `mcp/src` or `mcp/test` changed.
Scope: every tool registered in `mcp/src/server.ts`, its input schema, and the tests under `mcp/test` that exercise it.

## Summary

- Three tools are registered: `cheapshot_ocr` (`mcp/src/server.ts:159`), `cheapshot_video` (`mcp/src/server.ts:211`) and `cheapshot_ledger` (`mcp/src/server.ts:233`). One resource is also registered: `cheapshot://ledger` (`mcp/src/server.ts:301`). The resource is not a tool and is noted below the table.
- Every tool has at least one end-to-end test in `mcp/test/server.test.ts`, which drives it through an in-memory MCP transport with a fake binary on PATH (`mcp/test/fake-bin/cheapshot`).
- `mcp/test/run.test.ts` tests the process runner (`mcp/src/run.ts`: flag-dropping retries, the text-shaped refusal, timeouts, the private TMPDIR) and calls no tool, so it has no cell in the table. The line-level coverage survey of the same code is `docs/analysis/test-gaps-mcp.md` (CHE-570); this file is the per-tool and per-argument view.
- Every tool argument has at least one test of its argv builder in `mcp/test/args.test.ts` or `mcp/test/ledger-by-session.test.ts`. The builder is the layer that decides what reaches the binary, so those tests are the first line of defence for argument handling.
- Coverage is uneven. The `cheapshot_ocr` arguments and `cheapshot_ledger`'s `by_session` are exercised end to end. `cheapshot_video`'s `max_frames`, `dedupe` and opted-in `raw` are asserted only by the builder test, never by a server call; `scene` is passed by one server call (`mcp/test/server.test.ts:101`) but its argv is not asserted there.
- The guards that keep redaction from narrowing are tested at the server boundary: `raw` without the opt-in is refused before the binary runs (`mcp/test/server.test.ts:328`), a path that looks like a flag never reaches the binary (`mcp/test/server.test.ts:273`), and a text-shaped result from an old binary is refused (`mcp/test/server.test.ts:454`). `quoteSessionId` is tested at `mcp/test/ledger-by-session.test.ts:16`.
- The read budget change (#231, `CHEAPSHOT_READ_BUDGET`) touched no MCP source or test. The server hands its own environment to the binary (`mcp/src/run.ts:141`), so the variable reaches MCP reads, which the binary documents as intended (`Sources/CheapshotCore/OCR/OCR.swift:45-46`, `:59`). The MCP fake binary's new `FAKE_ENV_LOG` knob is used only by the plugin tests' copy today; no MCP test reads it.
- Every read passes `--all-rules`, `--via mcp`, `--session <id>` and, for named paths, `--no-text-files`; each of those is pinned (`mcp/test/args.test.ts:110`, `:140`, `:152`, `:129`). The ledger report takes none of them, also pinned.

TLDR: All three tools and all of their arguments have at least one test; the gaps are end-to-end tests for video `max_frames`, `dedupe` and opted-in `raw`, plus `scene` argv at the server, schema range rejection and a few server-boundary error paths.

## Tools

| Tool | Arguments (as declared in the input schema) | server.ts | Test that covers it |
|---|---|---|---|
| `cheapshot_ocr` | `paths` (string array), `newest` ({`dir` string, `count` int >= 1}), `raw` (boolean), `min_confidence` (number 0 to 1), `pages` (string, "N" or "N-M", at most 20 pages) | `mcp/src/server.ts:159`, schema at `:168-177` | `mcp/test/server.test.ts:47` (paths, default redaction), `:188` (newest without dir), `:195` (newest PDF over the page cap), `:207` (newest.dir and count, probed paths), `:345` (raw opted in reaches `--raw`), `:393` (min_confidence raised floor), `:61` (pages on a PDF), `:69` (PDF over the cap refused), `:82` (neither paths nor newest), `:273` (flag-shaped path refused before the binary runs), `:290` (PDF behind an image-named symlink is probed), `:311` (probe sends no `--` marker), `:454` (text file refused on a binary without `--no-text-files`); builder tests at `mcp/test/args.test.ts:8`, `:12`, `:17`, `:27`, `:118`, `:129` |
| `cheapshot_video` | `path` (string), `scene` (number 0 to 1), `max_frames` (int >= 1), `dedupe` (number 0 to 1), `raw` (boolean) | `mcp/src/server.ts:211`, schema at `:218-224` | `mcp/test/server.test.ts:101` (path end to end; `scene` is passed but its argv is not asserted), `:328` (raw without opt-in refused), `:470` (empty transcript is not judged by the image OCR rule), `:482` (read tagged `--via mcp`); builder test at `mcp/test/args.test.ts:32` (all flags, including `max_frames`, `dedupe` and opted-in `raw`), `:86` (flag-shaped path refused), `:92` (raw refused without the opt-in) |
| `cheapshot_ledger` | `days` (int >= 1), `by_mode` (boolean), `by_session` (boolean) | `mcp/src/server.ts:233`, schema at `:245-249` | `mcp/test/server.test.ts:111` (days), `:121` and `:167` (by_mode, including the argv), `:141` (by_session, quoting and grouping), `:159` (by_mode and by_session together), `:516`, `:530`, `:555` (real-savings split on the summary and rows); builder tests at `mcp/test/args.test.ts:38`, `:43` and `mcp/test/ledger-by-session.test.ts:6`, `:11` |

The `cheapshot://ledger` resource (`mcp/src/server.ts:301-316`) takes no arguments and is not a tool, so it has no row above. It is covered by `mcp/test/server.test.ts:179` (the summary as JSON) and `mcp/test/server.test.ts:260` (non-JSON stdout becomes an error object).

## Tools or arguments with no test

No tool and no argument is entirely untested. The following arguments have no end-to-end server test; their only coverage is the argv builder, which proves what would reach the binary but not the tool result:

- `cheapshot_video` `max_frames`: builder test only (`mcp/test/args.test.ts:32`). No server call passes it.
- `cheapshot_video` `dedupe`: builder test only (`mcp/test/args.test.ts:32`). No server call passes it.
- `cheapshot_video` `scene`: `mcp/test/server.test.ts:101` passes it but asserts only the transcript, so the `--scene` argv is pinned only by the builder test (`mcp/test/args.test.ts:32`).
- `cheapshot_video` `raw` when opted in: builder test only (`mcp/test/args.test.ts:32`). The server test at `mcp/test/server.test.ts:328` covers the refusal, not the `--raw` run.
- `cheapshot_ocr` `min_confidence` together with `pages`: `mcp/test/server.test.ts:393` covers `min_confidence` alone and `mcp/test/args.test.ts:12` covers the argv, but the branch at `mcp/src/server.ts:185` that passes `raisedFloor` into the pages path has no test.
- `cheapshot_ocr` with both `paths` and `newest`: `mcp/src/server.ts:187` prefers `paths` when both are given, and no test passes both.
- Schema range rejection: `scene`, `dedupe` and `min_confidence` outside 0 to 1, `days` below 1 and `newest.count` below 1 are refused by zod before the handler runs. No test asserts a range error; the only schema refusal pinned is a missing required field (`newest` without `dir`, `mcp/test/server.test.ts:188`), which the SDK turns into an error result.
- `newest.dir` that is relative, at the server boundary: `mcp/test/args.test.ts:78` covers the builder; `mcp/test/server.test.ts:188` covers a missing dir only.
- `pages` over the cap at the server boundary: `mcp/test/args.test.ts:118` covers the builder; no server call passes an over-cap range.

## Follow-ups

1. Add a server-level test that passes `scene`, `max_frames` and `dedupe` to `cheapshot_video` and asserts the argv through `FAKE_LOG`, using the pattern at `mcp/test/server.test.ts:482`.
2. Add a server-level test that passes `raw: true` to `cheapshot_video` with `CHEAPSHOT_ALLOW_RAW=1` and asserts `--raw` in the argv.
3. Add a test for `min_confidence` with `pages`, so the `raisedFloor` hand-off at `mcp/src/server.ts:185` is pinned.
4. Add a test that passes both `paths` and `newest` and asserts that `paths` wins and the newest probe does not run.
5. Add schema rejection tests for out-of-range `scene`, `dedupe` and `min_confidence`, and for `days` and `newest.count` below 1.
6. Add server-boundary tests for an over-cap `pages` range and a relative `newest.dir`, so the error text the model sees is pinned, not only the builder throw.
7. Optional: an MCP test that uses the fake binary's `FAKE_ENV_LOG` to pin that `CHEAPSHOT_READ_BUDGET` reaches the binary on an MCP read, the opposite of the plugin hooks, so a later env scrub in `mcp/src/run.ts` cannot drop it unnoticed.

These are coverage gaps only. The inventory itself changes no source or test.
