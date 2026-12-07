# MCP source export inventory

Read-only call map of the four TypeScript files under `mcp/src` written at origin/main `a63fa96d` (2026-12-07) and checked against the current tree, origin/main `e5a2ec19`; nothing under `mcp/src` or the `mcp/test/*.test.ts` files changed between the two (only `mcp/test/fake-bin/cheapshot` did, cited here at `e5a2ec19`). Nothing here changes a source file. Every claim cites a `file:line` in this tree.

The package ships one entry point, `mcp/src/index.ts`, which starts a stdio server and calls `createServer()` (`mcp/src/index.ts:5`). Its `bin` field points at `dist/src/index.js` (`mcp/package.json:10`), so the runtime surface is the MCP tools registered in `mcp/src/server.ts`, not the exported symbols themselves. The exports below are the module-level API that the tests and the server's own files reach for.

## Summary

- 31 exports across three source files: 19 in `mcp/src/args.ts`, 9 in `mcp/src/run.ts` and 3 in `mcp/src/server.ts`. `mcp/src/index.ts` exports nothing.
- The live tool surface is registered, not exported: `cheapshot_ocr` (`mcp/src/server.ts:159`), `cheapshot_video` (`mcp/src/server.ts:211`), `cheapshot_ledger` (`mcp/src/server.ts:233`) and the `cheapshot://ledger` resource (`mcp/src/server.ts:301`).
- 13 exports are imported by another source file: `ALL_RULES`, `NO_TEXT_FILES`, `VIA` and `SESSION` into `mcp/src/run.ts:6`; `ocrArgs`, `videoArgs`, `ledgerArgs`, `PAGE_CAP`, `ALL_RULES`, `NO_TEXT_FILES` and the `OcrInput`, `VideoInput` and `LedgerInput` types into `mcp/src/server.ts:5`; `runCheapshot` into `mcp/src/server.ts:4`; `createServer` into `mcp/src/index.ts:3`.
- Three exports are imported only by tests: `rawAllowed` (`mcp/test/args.test.ts:3`), `SESSION_ID` (`mcp/test/args.test.ts:3`, `mcp/test/server.test.ts:10`) and `quoteSessionId` (`mcp/test/ledger-by-session.test.ts:17`).
- 15 exports have no importer outside their own file. One of those, `OLD_BINARY_LINE`, has no reference at all, inside or outside its file (`mcp/src/run.ts:97`).

## Exports

### mcp/src/args.ts

| Export | Defined | Used by |
|---|---|---|
| `PAGE_CAP` | `mcp/src/args.ts:5` | `mcp/src/server.ts:5` (import), `mcp/src/server.ts:140`, `mcp/src/server.ts:167`; test `mcp/test/args.test.ts:50` |
| `OcrInput` (interface) | `mcp/src/args.ts:7` | `mcp/src/args.ts:104` (parameter), `mcp/src/server.ts:179` (type import at `mcp/src/server.ts:5`) |
| `VideoInput` (interface) | `mcp/src/args.ts:15` | `mcp/src/args.ts:135` (parameter), `mcp/src/server.ts:226` (type import at `mcp/src/server.ts:5`) |
| `LedgerInput` (interface) | `mcp/src/args.ts:23` | `mcp/src/args.ts:147` (parameter), `mcp/src/server.ts:251` (type import at `mcp/src/server.ts:5`) |
| `RAW_ENV` | `mcp/src/args.ts:28` | `mcp/src/args.ts:32`, `mcp/src/args.ts:39` only; no importer |
| `rawAllowed` | `mcp/src/args.ts:31` | `mcp/src/args.ts:38`; test `mcp/test/args.test.ts:99` |
| `assertRawAllowed` | `mcp/src/args.ts:37` | `mcp/src/args.ts:105`, `mcp/src/args.ts:136` only; no importer |
| `ALL_RULES` | `mcp/src/args.ts:48` | `mcp/src/args.ts:108`, `mcp/src/args.ts:138`; `mcp/src/run.ts:6` (import), `mcp/src/run.ts:76`, `mcp/src/run.ts:97`; `mcp/src/server.ts:5` (import), `mcp/src/server.ts:127` |
| `NO_TEXT_FILES` | `mcp/src/args.ts:57` | `mcp/src/args.ts:125`; `mcp/src/run.ts:6` (import), `mcp/src/run.ts:40`, `mcp/src/run.ts:76`; `mcp/src/server.ts:5` (import), `mcp/src/server.ts:127` |
| `VIA` | `mcp/src/args.ts:64` | `mcp/src/args.ts:65`; `mcp/src/run.ts:6` (import), `mcp/src/run.ts:76`, `mcp/src/run.ts:79` |
| `VIA_MCP` | `mcp/src/args.ts:65` | `mcp/src/args.ts:108`, `mcp/src/args.ts:138` only; no importer |
| `SESSION` | `mcp/src/args.ts:73` | `mcp/src/args.ts:75`; `mcp/src/run.ts:6` (import), `mcp/src/run.ts:76`, `mcp/src/run.ts:79` |
| `SESSION_ID` | `mcp/src/args.ts:74` | `mcp/src/args.ts:75`; tests `mcp/test/args.test.ts:9`, `mcp/test/server.test.ts:220` |
| `parsePages` | `mcp/src/args.ts:79` | `mcp/src/args.ts:113` only; no importer |
| `assertNotOption` | `mcp/src/args.ts:91` | `mcp/src/args.ts:98`, `mcp/src/args.ts:124`, `mcp/src/args.ts:137` only; no importer |
| `assertAbsoluteDir` | `mcp/src/args.ts:97` | `mcp/src/args.ts:128` only; no importer |
| `ocrArgs` | `mcp/src/args.ts:104` | `mcp/src/server.ts:5` (import), `mcp/src/server.ts:181`, `mcp/src/server.ts:195`; tests `mcp/test/args.test.ts:9` and later calls |
| `videoArgs` | `mcp/src/args.ts:135` | `mcp/src/server.ts:5` (import), `mcp/src/server.ts:228`; test `mcp/test/args.test.ts:33` |
| `ledgerArgs` | `mcp/src/args.ts:147` | `mcp/src/server.ts:5` (import), `mcp/src/server.ts:253`, `mcp/src/server.ts:308`; tests `mcp/test/args.test.ts:39`, `mcp/test/ledger-by-session.test.ts:7` |

### mcp/src/run.ts

| Export | Defined | Used by |
|---|---|---|
| `RunResult` (interface) | `mcp/src/run.ts:8` | `mcp/src/run.ts:23`, `mcp/src/run.ts:121` only; no importer |
| `RUN_TIMEOUT_MS` | `mcp/src/run.ts:14` | `mcp/src/run.ts:23` only; no importer |
| `KILL_GRACE_MS` | `mcp/src/run.ts:17` | `mcp/src/run.ts:23` only; no importer |
| `runCheapshot` | `mcp/src/run.ts:23` | `mcp/src/server.ts:4` (import), `mcp/src/server.ts:108`, `mcp/src/server.ts:127`, `mcp/src/server.ts:253`, `mcp/src/server.ts:308`; test `mcp/test/run.test.ts:5` and its calls |
| `textShapedFiles` | `mcp/src/run.ts:53` | `mcp/src/run.ts:41` only; no importer |
| `DROPPABLE` | `mcp/src/run.ts:76` | `mcp/src/run.ts:30`, `mcp/src/run.ts:32` only; no importer |
| `dropFlag` | `mcp/src/run.ts:82` | `mcp/src/run.ts:34` only; no importer |
| `unknownOptionLine` | `mcp/src/run.ts:92` | `mcp/src/run.ts:32`, `mcp/src/run.ts:97` only; no importer |
| `OLD_BINARY_LINE` | `mcp/src/run.ts:97` | No reference in any file |

### mcp/src/server.ts

| Export | Defined | Used by |
|---|---|---|
| `VERSION` | `mcp/src/server.ts:17` | `mcp/src/server.ts:157` only; no importer |
| `quoteSessionId` | `mcp/src/server.ts:151` | `mcp/src/server.ts:293`; test `mcp/test/ledger-by-session.test.ts:17` (dynamic import) |
| `createServer` | `mcp/src/server.ts:156` | `mcp/src/index.ts:3` (import), `mcp/src/index.ts:5`; test `mcp/test/server.test.ts:20` |

## Unused exports

These 15 exports have no importer in another file. Each is used, if at all, only inside the module that defines it.

Internal-only, used by the defining file:

- `RAW_ENV` (`mcp/src/args.ts:28`), read at `mcp/src/args.ts:32` and `mcp/src/args.ts:39`.
- `assertRawAllowed` (`mcp/src/args.ts:37`), called at `mcp/src/args.ts:105` and `mcp/src/args.ts:136`.
- `VIA_MCP` (`mcp/src/args.ts:65`), spread at `mcp/src/args.ts:108` and `mcp/src/args.ts:138`.
- `parsePages` (`mcp/src/args.ts:79`), called at `mcp/src/args.ts:113`.
- `assertNotOption` (`mcp/src/args.ts:91`), called at `mcp/src/args.ts:98`, `mcp/src/args.ts:124` and `mcp/src/args.ts:137`.
- `assertAbsoluteDir` (`mcp/src/args.ts:97`), called at `mcp/src/args.ts:128`.
- `RunResult` (`mcp/src/run.ts:8`), used at `mcp/src/run.ts:23` and `mcp/src/run.ts:121`.
- `RUN_TIMEOUT_MS` (`mcp/src/run.ts:14`), used at `mcp/src/run.ts:23`.
- `KILL_GRACE_MS` (`mcp/src/run.ts:17`), used at `mcp/src/run.ts:23`.
- `textShapedFiles` (`mcp/src/run.ts:53`), called at `mcp/src/run.ts:41`.
- `DROPPABLE` (`mcp/src/run.ts:76`), used at `mcp/src/run.ts:30` and `mcp/src/run.ts:32`.
- `dropFlag` (`mcp/src/run.ts:82`), called at `mcp/src/run.ts:34`.
- `unknownOptionLine` (`mcp/src/run.ts:92`), called at `mcp/src/run.ts:32` and `mcp/src/run.ts:97`.
- `VERSION` (`mcp/src/server.ts:17`), used at `mcp/src/server.ts:157`.

Dead, with no reference at all:

- `OLD_BINARY_LINE` (`mcp/src/run.ts:97`). It is computed from `unknownOptionLine(ALL_RULES)` and never read; the retry loop builds the line per flag instead (`mcp/src/run.ts:32`), and the tests get the literal from the fake binary (`mcp/test/fake-bin/cheapshot:35`), not from this export.

Test-only, imported by a test but by no other source file. These are used, so they are not in the unused list, but they are not part of the server's runtime API:

- `rawAllowed` (`mcp/src/args.ts:31`), imported at `mcp/test/args.test.ts:3`.
- `SESSION_ID` (`mcp/src/args.ts:74`), imported at `mcp/test/args.test.ts:3` and `mcp/test/server.test.ts:10`.
- `quoteSessionId` (`mcp/src/server.ts:151`), imported at `mcp/test/ledger-by-session.test.ts:17`.

## Follow-ups

1. Delete `OLD_BINARY_LINE` at `mcp/src/run.ts:97`. Nothing reads it: `mcp/src/run.ts:32` calls `unknownOptionLine` directly, and the fake binary prints the literal itself (`mcp/test/fake-bin/cheapshot:35`). Its doc comment at `mcp/src/run.ts:96` goes with it.
2. Drop `export` from the internal-only helpers if they are not meant as API: the 14 names in the internal-only list above. The module boundary is the server's registered tools (`mcp/src/server.ts:159`, `mcp/src/server.ts:211`, `mcp/src/server.ts:233`), not these helpers. For the six helpers named in follow-up 4 this is an alternative to that follow-up, not a companion: direct tests in `mcp/test/*.test.ts` need the export.
3. Keep `ocrArgs`, `videoArgs`, `ledgerArgs`, `PAGE_CAP`, `runCheapshot` and `createServer` exported: they have real importers (`mcp/src/server.ts:4-5`, `mcp/src/index.ts:3`) and tests (`mcp/test/args.test.ts:3`, `mcp/test/run.test.ts:5`, `mcp/test/server.test.ts:9`).
4. Consider direct tests for `parsePages`, `assertNotOption`, `assertAbsoluteDir`, `textShapedFiles`, `dropFlag` and `unknownOptionLine`. They are exported (`mcp/src/args.ts:79`, `mcp/src/args.ts:91`, `mcp/src/args.ts:97`, `mcp/src/run.ts:53`, `mcp/src/run.ts:82`, `mcp/src/run.ts:92`) but only exercised indirectly through `ocrArgs` and `runCheapshot` (`mcp/test/args.test.ts:28`, `mcp/test/run.test.ts:110`). This is the alternative to dropping their `export` under follow-up 2: pick one per helper.
5. Leave the test-only exports (`rawAllowed`, `SESSION_ID`, `quoteSessionId`) as they are unless the tests move; removing them would break `mcp/test/args.test.ts:3`, `mcp/test/server.test.ts:10` and `mcp/test/ledger-by-session.test.ts:17`.
6. No export lives in `mcp/src/index.ts`; it is an entry script only (`mcp/src/index.ts:5`), so treat `mcp/package.json:10` and the registered tools as the package's public surface.
