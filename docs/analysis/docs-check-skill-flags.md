# Docs check: plugin SKILL.md flags against Options.swift

Advisory and read-only. Every command-line flag named in
`plugin/skills/cheapshot/SKILL.md` is checked against the argument parser in
`Sources/CheapshotCLI/Options.swift`. Built on origin/main 6f0ac742; reviewed against the
current tree origin/main e5a2ec19 (Options.swift and SKILL.md are unchanged between the two;
plugin/hooks/cheapshot-read.sh gained 4 lines, and its line numbers below are the current
tree's). No source or plugin file is changed by this check.

## Summary

- SKILL.md names 13 long flags and 2 subcommands: `--all-rules`, `--json`, `--stats`,
  `--newest`, `--pages`, `--video`, `--text`, `--raw`, `--ledger`, `--by-mode`,
  `--by-session`, `--rules`, `--version`, plus `mask` and `allow`.
- All 15 resolve to a parser case in Options.swift. No named flag is missing, renamed, or
  rejected by the current parser.
- The five `CHEAPSHOT_*` names in SKILL.md are environment variables, not flags. Options.swift
  does not parse them. The Read hook reads `CHEAPSHOT_PASSTHROUGH` and `CHEAPSHOT_STRICT`, the
  warm-up hook reads `CHEAPSHOT_NO_WARM`, cheapshot-mcp reads `CHEAPSHOT_ALLOW_RAW`, and the
  binary itself reads `CHEAPSHOT_RULES` when no `--rules` is given.
- `--arg` at SKILL.md:164 is a `jq` option inside the hook's reply example, not a cheapshot
  flag.
- Mismatches: none at the name level. One wording point is noted under Mismatches, and a
  version range that looked like a mismatch is shown to agree. Flags and a subcommand that Options.swift parses but SKILL.md never names are
  listed under Follow-ups.

TLDR: every flag the skill names exists in Options.swift; the skill omits several real flags,
which is a documentation gap, not a defect.

## Flags checked

One row per flag or subcommand named in SKILL.md, with the parser line that handles it.

| Name (SKILL.md) | Parsed at (Options.swift) | Note |
|---|---|---|
| `--all-rules` (SKILL.md:29,30,31,32,33,34,43,46,48) | Options.swift:267 (main parse), Options.swift:153 (mask parse) | Sets `allRules` (Options.swift:39). Mask accepts it and it changes nothing (Options.swift:122). |
| `--json` (SKILL.md:30) | Options.swift:252 (main parse), Options.swift:151 (mask parse), Options.swift:610 (redact parse) | Sets `json`. |
| `--stats` (SKILL.md:30) | Options.swift:253 | Sets `stats`; the savings line goes to stderr from the runner. |
| `--newest` (SKILL.md:31,90) | Options.swift:292 | Takes an optional directory then an optional count; a count below 1 is refused (Options.swift:237). |
| `--pages` (SKILL.md:32) | Options.swift:280 (main parse), Options.swift:577 (redact parse) | Shared parser at Options.swift:65 accepts `N` or `N-M` with `N >= 1`. |
| `--video` (SKILL.md:33) | Options.swift:282 | Sets the video input. |
| `--text` (SKILL.md:34) | Options.swift:281 | Sets the text input; `-` means stdin (Options.swift:16). |
| `--raw` (SKILL.md:35,95) | Options.swift:251 | Clears `redact`. |
| `--ledger` (SKILL.md:36,37,38) | Options.swift:256 | Selects the ledger mode (Options.swift:362). |
| `--by-mode` (SKILL.md:37) | Options.swift:258 | Passed to the ledger command; needs `--ledger` (Options.swift:365). |
| `--by-session` (SKILL.md:38) | Options.swift:259 | Passed to the ledger command; needs `--ledger` (Options.swift:366). |
| `--rules` (SKILL.md:61) | Options.swift:265 (main parse), Options.swift:152 (mask parse), Options.swift:544 (redact parse) | Sets `rulesPath`. |
| `--version` (SKILL.md:71) | Options.swift:184 | Returns the version command. |
| `mask` subcommand (SKILL.md:39,51) | Options.swift:191 (dispatch), Options.swift:125 (parser) | Takes exactly one image; `--out` must end in `.png` (Options.swift:172). |
| `allow` subcommand (SKILL.md:40) | Options.swift:185 | Takes exactly one path and refuses a path that starts with `-` (Options.swift:188). |

Names in SKILL.md that are not cheapshot CLI flags:

| Name (SKILL.md) | Parsed at (Options.swift) | Note |
|---|---|---|
| `CHEAPSHOT_PASSTHROUGH=1` (SKILL.md:24,57) | not found | Environment variable read by the Read hook. |
| `CHEAPSHOT_STRICT=1` (SKILL.md:58) | not found | Environment variable read by the Read hook. |
| `CHEAPSHOT_NO_WARM=1` (SKILL.md:59) | not found | Environment variable read by the warm-up hook. |
| `CHEAPSHOT_ALLOW_RAW=1` (SKILL.md:60,85) | not found | Environment variable read by cheapshot-mcp (mcp/src/args.ts:28), not by the hook. |
| `CHEAPSHOT_RULES=<file>` (SKILL.md:61) | not found | Environment variable read by the binary when no `--rules` is given (Sources/CheapshotCore/Pipeline/Pipeline.swift:30); the hook does not turn it into `--rules`. |
| `--arg` (SKILL.md:164) | not found | `jq` option in the hook reply example, not a cheapshot flag. |

## Mismatches

No flag name in SKILL.md is absent from Options.swift, and no parser case uses a different
spelling. One wording point, plus one range that only looks like a mismatch:

1. Version range for `--all-rules` (no mismatch). SKILL.md:48-50 says an unknown
   `cheapshot: unknown option --all-rules` means the binary is "0.6.0 or older, or a main build
   from before rules v2". The plugin hook says "older than 0.6.5"
   (plugin/hooks/cheapshot-read.sh:919, :934). Both describe the same binaries: no 0.6.1 to
   0.6.4 was ever released (the tags go v0.6.0, v0.6.5; CHANGELOG.md:179 and :247), the flag
   arrived in 0.6.5 (CHANGELOG.md:202), and CHANGELOG.md:205 uses the skill's own wording.
   Optional: say "older than 0.6.5" in both places so a reader need not check the tags.

2. "mask needs no flag". SKILL.md:51 says `cheapshot mask` "always runs every rule and needs no
   flag". Options.swift:139-154 shows mask accepts `--out`, `--json`, `--rules`, `--all-rules`
   and `--min-conf`. The sentence is true as written (no flag is required), but it can read as
   if mask takes none. `--rules` adds user rules and `--min-conf` can raise the confidence floor
   (raise only, Options.swift:161). Advisory wording fix, no behavior defect.

## Follow-ups

Flags and a subcommand that Options.swift parses but SKILL.md never names. None of these
changes behavior; they are documentation gaps for a later edit of SKILL.md.

1. `--no-ledger` (Options.swift:254, Options.swift:611). The hook passes it on its probe and
   text runs (plugin/hooks/cheapshot-read.sh:656, :991), not on the main read, which records
   the ledger line.
2. `--session` (Options.swift:270) and `--via` (Options.swift:271). The plugin tags every run
   with both (plugin/hooks/cheapshot-read.sh:941,944). SKILL.md:38 only says "the plugin tags
   each run with the session id" and names neither flag.
3. `--note-passthrough` (Options.swift:193), the hook's pass-through ledger record.
4. `--clipboard` (Options.swift:283) and `--clipboard-out` (Options.swift:284), the pasteboard
   input and output mode.
5. `--force-ocr` (Options.swift:255), `--min-conf` (Options.swift:261), `--scene`
   (Options.swift:262), `--max-frames` (Options.swift:263), `--dedupe` (Options.swift:264),
   `--frames-at` (Options.swift:285), `--chapters` (Options.swift:290) and `--cleanshot`
   (Options.swift:301).
6. `--migrate` (Options.swift:257), `--days` (Options.swift:260), `--preset`
   (Options.swift:266), `--no-text-files` (Options.swift:268) and `--list-rules`
   (Options.swift:269).
7. The whole `redact` subcommand (Options.swift:192, parser at Options.swift:482) is absent from
   SKILL.md, along with its flags `--out-dir` (Options.swift:515), `--beside`
   (Options.swift:532), `--on-clash` (Options.swift:533), `--quality` (Options.swift:567),
   `--max-pages` (Options.swift:588), `--dpi` (Options.swift:598) and `--dry-run`
   (Options.swift:609).
8. `--out` for mask (Options.swift:139) is not named, so an agent cannot discover how to choose
   the masked copy's path from the skill alone.
9. `--help` and `-h` (Options.swift:183) are not named. Minor.
