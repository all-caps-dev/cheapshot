# Site ledger page against the ledger code (CHE-748)

Read-only docs check built at df614ee7; every file:line is anchored at 2fa5326, the branch base (no cite in this report moved between the two trees). Compared `site/src/content/docs/ledger.md` (200 lines) with `Sources/CheapshotPortable/Ledger/Ledger.swift` (543 lines), `Sources/CheapshotPortable/Ledger/LedgerMigration.swift` (140 lines) and the ledger flags in `Sources/CheapshotCLI/Options.swift` and `Sources/CheapshotCLI/Runner.swift`, with the backing call sites in `Sources/CheapshotCore/Pipeline/Pipeline.swift` (833 to 870), `Sources/CheapshotCLI/RedactCommand.swift`, `Package.swift`, `plugin/scripts/cheapshot-statusline.sh`, `plugin/hooks/cheapshot-read.sh`, `mcp/src/args.ts` and `mcp/src/server.ts` read for the claims they carry. No source, test or doc file other than this one was changed.

## Summary

The page's core contract holds against the code. The macOS path rule, the sample line shapes and their sorted key order, the one-line-per-kind rule, the `raw`, `rules_off` and `passthrough` semantics, the `saved_real` split and its two edge cases, the `--by-mode` and `--by-session` behavior with the exit-2 refusals, the migrate marker story and the PDF-estimate note are all backed, item by item below (20 matches). The arithmetic in both sample tables reproduces from the code's formulas.

The gaps are five, all narrow: the raw-runs and passthroughs text lines are gated as a pair, not each on its own value; the `modes` JSON objects carry a smaller key set than "the same keys plus `mode`" implies; an empty `--session` value writes no key; the `mode` value list leaves out `redact`, which `cheapshot redact` writes and which counts in the totals; and the status line quotes `saved_real` only, not `percent_real`. None reverses a stated result; each narrows or completes one.

Review pass (Claude, 2026-12-09): dropped three build mismatches that do not hold (Windows path, by-session pass-through exclusion, `prompt_hook` producer; see the note after Mismatches), added the `redact` mode and status line mismatches, corrected the join-note citation (no repo doc carries the 70% figure), the page line count and the Summary counts.

## Matches

1. **The macOS ledger path.** "Where it lives" gives `$CHEAPSHOT_HOME/ledger.jsonl` when the var is set and non-empty, else `~/Library/Application Support/cheapshot/ledger.jsonl`. Cite: site/src/content/docs/ledger.md:11-13; Sources/CheapshotPortable/Ledger/Ledger.swift:181-184 (resolveURL) and :214-219 (the same two rules in `location`).

2. **The run sample line.** Key order is the encoder's sorted-keys order, and `saved` is `image_tokens` minus `text_tokens`, floored at 0: 1550 - 54 = 1496. Cite: site/src/content/docs/ledger.md:18; Sources/CheapshotPortable/Ledger/Ledger.swift:286 (`.sortedKeys`) and :55.

3. **One line per kind, and the four named mode values.** `image`, `pdf` and `video` are written by reads, `passthrough` by the hook notes; a mixed PDF and screenshot run writes one line per kind present, pdf before image. (The list is not complete: see Mismatch 4.) Cite: site/src/content/docs/ledger.md:21-22; Sources/CheapshotCore/Pipeline/Pipeline.swift:848-855; Sources/CheapshotCLI/Runner.swift:1032 (video); Sources/CheapshotPortable/Ledger/Ledger.swift:63 (passthrough).

4. **PDF totals are estimates, image and video are measured.** The code's own comment carries the same split, and a video line counts real frames as its inputs. Cite: site/src/content/docs/ledger.md:22-24, 195-200; Sources/CheapshotCore/Pipeline/Pipeline.swift:835-837; Sources/CheapshotCLI/Runner.swift:1032 (`inputs: t.frameCount`).

5. **`redactions` is the hit count across every rule.** The rule report's `total` is the sum of its per-rule counts, and that is what the entry records. Cite: site/src/content/docs/ledger.md:26; Sources/CheapshotPortable/Redaction/Redactor.swift:5; Sources/CheapshotCore/Pipeline/Pipeline.swift:853.

6. **0.6.0 added 24 built-in rule entries.** The 0.6.0 changelog says "24 new rules". The catalog today lists 38 entries, consistent with the later additions. Cite: site/src/content/docs/ledger.md:26-27; CHANGELOG.md:272; Sources/CheapshotPortable/Redaction/RuleCatalog.swift:51-90.

7. **The `raw` key.** `--raw` adds `"raw": true`; a redacted run has no `raw` key, so old and new redacted lines look the same. Cite: site/src/content/docs/ledger.md:30-31; Sources/CheapshotCore/Pipeline/Pipeline.swift:857-862; Sources/CheapshotPortable/Ledger/Ledger.swift:14-16.

8. **The `rules_off` key.** A run with any built-in rule off by the rules file or `--preset` records the count of disabled built-ins; a run with every built-in on has no key. Cite: site/src/content/docs/ledger.md:33-36; Sources/CheapshotCLI/Runner.swift:254 (`mark.disabled.count`) and :90-98 (a mark only when the selection is weakened); Sources/CheapshotPortable/Ledger/Ledger.swift:20-22, 47.

9. **The passthrough line.** A zero-token line with `mode` `passthrough`, `inputs` 1 and a reason, never a path; the key order in the sample is the sorted-keys order, and the reason list `allow`, `passthrough_env`, `error`, `over_cap`, `no_text` is the code's. Cite: site/src/content/docs/ledger.md:38-45; Sources/CheapshotPortable/Ledger/Ledger.swift:62-64, 34-37; Sources/CheapshotCLI/Options.swift:193-199.

10. **Passthrough lines stay out of the savings.** `summary` filters them from every counter. Cite: site/src/content/docs/ledger.md:46; Sources/CheapshotPortable/Ledger/Ledger.swift:387-388.

11. **The two extra counters and their JSON keys.** `--ledger` counts raw runs and pass-throughs, and `--json` always carries `raw_runs` and `passthroughs`. Cite: site/src/content/docs/ledger.md:47-49; Sources/CheapshotPortable/Ledger/Ledger.swift:403-404; Sources/CheapshotCLI/Runner.swift:300.

12. **`--no-ledger` reads without recording.** Cite: site/src/content/docs/ledger.md:56; Sources/CheapshotCLI/Runner.swift:251.

13. **`--days` and the status line call.** The window filter is `now - days*86400`, `--json` adds `window_days` when `--days` was given, and the status line segment runs exactly `cheapshot --ledger --json --days 7`. Cite: site/src/content/docs/ledger.md:59-61; Sources/CheapshotPortable/Ledger/Ledger.swift:378-383; Sources/CheapshotCLI/Runner.swift:305; plugin/scripts/cheapshot-statusline.sh:31.

14. **`--by-mode`: order, JSON key, refusal.** Biggest saving first with a stable name tie-break, a `modes` array only with the flag, and `--by-mode` without `--ledger` is a usage error (exit 2). Cite: site/src/content/docs/ledger.md:66, 88-93; Sources/CheapshotPortable/Ledger/Ledger.swift:436; Sources/CheapshotCLI/Runner.swift:306-312; Sources/CheapshotCLI/Options.swift:365; Sources/CheapshotCLI/Runner.swift:12 (UsageError exits 2).

15. **Both sample tables reproduce.** The by-mode header form is `cheapshot ledger  (N days, by mode)` and the rows show runs, inputs, both token columns, saved, the truncated percent and redactions; every column sums to its TOTAL and 117689282/125892675, 1541275/1769456, 54423/96626 and 119284980/127758757 truncate to 93, 87, 56 and 93, as printed. The by-session table likewise: 1 plus 1 runs, 884 plus 812 inputs, and 1320890/1515000 and 1204556/1320000 give 87 and 91, ordered biggest saving first. Cite: site/src/content/docs/ledger.md:72-79, 108-114; Sources/CheapshotPortable/Ledger/Ledger.swift:402, 475-483, 509-517, 461.

16. **The `session` key.** Opaque, written verbatim, absent without the flag so earlier lines stay byte-identical; runs with no id group under `(untagged)` and that group's JSON `session` is `null`, not the display string. Cite: site/src/content/docs/ledger.md:104-106, 116-117; Sources/CheapshotPortable/Ledger/Ledger.swift:23-28, 57, 138-161; Sources/CheapshotCLI/Runner.swift:314-321.

17. **The via values, their refusals and the absent-key rule.** `read_hook`, `prompt_hook`, `mcp`, `cli` are the four values (a fifth, `auto_ocr`, was added on 2026-12-10, after this check); any other value or no value after the flag is a usage error; `--via` is refused with `--ledger` (and `--session` too) and with `--list-rules`; an untagged run writes no `via` key and reads as unknown, counted as real. Cite: site/src/content/docs/ledger.md:150-159, 164; Sources/CheapshotPortable/Ledger/Ledger.swift:40, 29-32, 394-396; Sources/CheapshotCLI/Options.swift:271-279, 327-335, 360-361. The in-repo callers match the table: the Read hook passes `read_hook` (plugin/hooks/cheapshot-read.sh:938) and the MCP server passes `mcp` (mcp/src/args.ts:64-65).

18. **The `saved_real` split and the two consumers.** `saved_alongside` is the prompt_hook share, `saved_real` is everything else (unknown included), the two add up to `saved`; `percent_real` is the rate over the non-prompt_hook lines, equals `percent` with no prompt_hook line and is 0 with nothing but prompt_hook lines; the text `prompt_hook` row prints only when such a line exists; the MCP `cheapshot_ledger` text quotes `saved_real` and `percent_real` and falls back to `saved` and `percent` as a pair on an older binary (the status line half of that sentence is Mismatch 5); every mode and session row carries its own pair, and a row's `saved` and `percent` still count every line. Cite: site/src/content/docs/ledger.md:161-175; Sources/CheapshotPortable/Ledger/Ledger.swift:394-407, 412-417, 425-434, 520-525, 109-110; Sources/CheapshotCLI/Runner.swift:302-304, 310, 320; mcp/src/server.ts:265-272, 279, 293-294.

19. **Migration.** 0.4.x wrote daily TSV files under `~/.claude/cheapshot-ledger/`; `--ledger --migrate` imports once, leaves the files, writes `migrated-tsv.json` next to the ledger so a later migrate is a no-op; only a real import writes the marker; a rerun after a part-way stop skips lines already in the ledger, says how many, and adds the rest; unparseable TSV lines are skipped and counted. Cite: site/src/content/docs/ledger.md:177-193; Sources/CheapshotPortable/Ledger/LedgerMigration.swift:5-7, 11, 50-53, 71-72, 81, 84-99, 101-106; Sources/CheapshotCLI/Runner.swift:265-293.

20. **The session and join notes.** The model-name section follows the struct, which carries `session` and no model field; the Read hook passes its session id (`cs_sess=$raw_sid`) and cheapshot-mcp mints one random id per server process and passes it with `--session` on every read. The "clock-only join tops out near 70%" figure is a measurement claim with no source in this repo (no repo doc carries it), so it is neither backed nor contradicted here. Cite: site/src/content/docs/ledger.md:119-137; Sources/CheapshotPortable/Ledger/Ledger.swift:6-32; plugin/hooks/cheapshot-read.sh:938; mcp/src/args.ts:67-75, 108, 138.

## Mismatches

1. **The two extra counters print as a pair, not each on its own value** (low). The page says the plain text "prints both only when they are not zero". The code prints both lines whenever the sum `rawRuns + passthroughs` is positive, so with raw runs 0 and two pass-throughs the text still shows `raw runs       0`. Cite: site/src/content/docs/ledger.md:47-48; Sources/CheapshotPortable/Ledger/Ledger.swift:529-530.

2. **"One object per mode with the same keys plus `mode`" overstates the row** (low). A mode object carries `mode`, `runs`, `inputs`, `image_tokens`, `text_tokens`, `saved`, `redactions`, `percent`, `saved_real`, `percent_real`. It does not carry the flat-total keys `days`, `path`, `raw_runs`, `passthroughs` or `saved_alongside` (nor `window_days`). Cite: site/src/content/docs/ledger.md:88-89; Sources/CheapshotCLI/Runner.swift:297-305 (flat) and :307-311 (rows).

3. **An empty `--session` value is not written verbatim** (low). The page says the string is written "verbatim as a `session` key" and the key is absent "without the flag"; `--session ""` also writes no key, because the parser maps an empty value to nil and both the writer and the entry init drop an empty id. Cite: site/src/content/docs/ledger.md:104-105; Sources/CheapshotCLI/Options.swift:270; Sources/CheapshotCLI/Runner.swift:256; Sources/CheapshotPortable/Ledger/Ledger.swift:57.

4. **The `mode` value list leaves out `redact`** (medium). The page lists `image`, `pdf`, `video` and `passthrough`. `cheapshot redact` writes one zero-token line per run with `mode` `redact` and `inputs` set to the number of copies written. It is not a pass-through, so it counts in `runs` and `inputs` of `--ledger` and shows as its own `redact` row in `--by-mode`, which the page never explains. Cite: site/src/content/docs/ledger.md:21; Sources/CheapshotCLI/RedactCommand.swift:185-186; Sources/CheapshotPortable/Ledger/Ledger.swift:388, 423.

5. **The status line quotes `saved_real` only, not `percent_real`** (low). The page says the status line segment and the MCP text "quote `saved_real` and `percent_real`". The status line prints one number, `cheapshot: <n> saved`; it reads `percent_real` only as a presence test for choosing `saved_real` over `saved`, and prints no percent. The MCP half of the sentence holds (Match 18). Cite: site/src/content/docs/ledger.md:171-173; plugin/scripts/cheapshot-statusline.sh:32-34.

Checked, does not hold (reported by the build as mismatches, removed in review):

- **Windows path missing from "Where it lives".** `Ledger.location` has a Windows rule, but no shipped code calls it (only tests); the CLI resolves the path with `resolveURL`, which is the macOS rule the page gives, and the `cheapshot` executable is built on Apple platforms only. Cite: site/src/content/docs/ledger.md:11-13; Sources/CheapshotCLI/Runner.swift:246-247; Sources/CheapshotPortable/Ledger/Ledger.swift:181-184; Package.swift:18-37.
- **Pass-through exclusion "stated for two views, holds for three".** The page says the lines "stay out of the savings and the `--by-mode` split"; `--by-session` also leaves them out, which the page does not deny. An omission, not a contradiction. Cite: site/src/content/docs/ledger.md:46; Sources/CheapshotPortable/Ledger/Ledger.swift:444.
- **`prompt_hook` producer not in this repo.** The page row says "a hook that adds text beside an image pasted into a prompt" and does not claim the plugin ships it. True that no script here passes `prompt_hook` (the plugin's `UserPromptSubmit` hook is the warm-up hook and writes no ledger line), but the page says nothing that this contradicts. Cite: site/src/content/docs/ledger.md:153; plugin/hooks/hooks.json:26-35; plugin/hooks/cheapshot-warm.sh:94.

## Follow-ups

1. Reword the counters note: the `raw runs` and `passthroughs` lines print together as soon as either count is non-zero, so one of them can show 0 (Ledger.swift:529-530).
2. State the mode-row key set exactly: the counter keys plus `mode`, `saved_real` and `percent_real`, not the flat total's `days`, `path`, `raw_runs`, `passthroughs`, `saved_alongside` or `window_days` (Runner.swift:307-311).
3. Add one clause: an empty `--session` value counts as unset and writes no key (Options.swift:270).
4. Add `redact` to the `mode` list: written by `cheapshot redact`, zero tokens, `inputs` is copies written, and it counts in runs and inputs and gets its own `--by-mode` row (RedactCommand.swift:185-186).
5. Say the status line shows `saved_real` (falling back to `saved`) and no percent; keep "`saved_real` and `percent_real`" for the MCP text only (cheapshot-statusline.sh:32-34).
