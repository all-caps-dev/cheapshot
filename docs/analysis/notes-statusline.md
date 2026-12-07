# Status line script: what it prints and when

Advisory note for CHE-664, written against `a63fa96d` and rechecked on 2026-12-07 against origin/main `e5a2ec19`. Read-only: no source or test file changed. Every claim cites the tree at `e5a2ec19`.

The script is one file, `plugin/scripts/cheapshot-statusline.sh`, with one test file, `plugin/tests/test-statusline.sh`, and one fake binary, `plugin/tests/fake-bin/cheapshot`.

## Purpose

- It is a Claude Code status line segment. It reads Claude Code's status JSON on stdin, ignores it, and prints one line, `cheapshot: 41.2k saved`, taken from `cheapshot --ledger --json --days 7` (`plugin/scripts/cheapshot-statusline.sh:2-9`, `plugin/scripts/cheapshot-statusline.sh:31`, `plugin/scripts/cheapshot-statusline.sh:34`).
- The number is `saved_real` when the payload also carries `percent_real`, and `saved` otherwise (`plugin/scripts/cheapshot-statusline.sh:5-8`, `plugin/scripts/cheapshot-statusline.sh:32`). `saved_real` leaves out ledger lines marked `prompt_hook`, which are text added beside a pasted image whose pixels already went to the model (`site/src/content/docs/ledger.md:160-172`).
- The pair rule (use `saved_real` only when `percent_real` is present too) makes the status line agree with the MCP ledger text and with the binary's own split (`site/src/content/docs/ledger.md:171-174`, `docs/analysis/review-PR-175.md:10`).
- The plugin manifest does not register a status line: `plugin/.claude-plugin/plugin.json` has no `statusLine` key, only `mcpServers`. Claude Code reads `statusLine` from the user's settings, so the user copies the script to `~/.claude/cheapshot-statusline.sh` and points settings at it (`site/src/content/docs/claude-code.md:260-277`, `docs/release-phase3.md:42-51`).
- It is built to never show an error: a missing binary, a missing `jq`, a cheapshot failure, or a non-numeric result all print nothing and exit 0 (`plugin/scripts/cheapshot-statusline.sh:29-33`).
- `--format N` is a test-only helper that prints the short form of N and exits before any binary or stdin work (`plugin/scripts/cheapshot-statusline.sh:9`, `plugin/scripts/cheapshot-statusline.sh:23-26`).
- CI requires the script to be executable and runs its test file in the `plugin-and-mcp` job on every pull request (`scripts/check-plugin.sh:64-65`, `.github/workflows/ci.yml:300-312`).

## Flow

1. `set -u` only (`plugin/scripts/cheapshot-statusline.sh:10`). There is no `set -e` and no `set -f`.
2. If the first argument is `--format`, it calls `short` on the second argument (default 0), prints a newline, and exits 0 (`plugin/scripts/cheapshot-statusline.sh:23-26`). This branch runs before stdin is read, so a caller can invoke it without piping.
3. Otherwise it drains stdin to `/dev/null` (`plugin/scripts/cheapshot-statusline.sh:28`). The status JSON is discarded; the tests pass JSON in and assert the output is unchanged (`plugin/tests/test-statusline.sh:11`, `plugin/tests/test-statusline.sh:16`).
4. It checks for `cheapshot` and then `jq` on PATH, exiting 0 silently if either is missing (`plugin/scripts/cheapshot-statusline.sh:29-30`).
5. It runs `cheapshot --ledger --json --days 7` with stderr dropped and exits 0 on a non-zero status (`plugin/scripts/cheapshot-statusline.sh:31`).
6. It pipes the output to `jq -r` with the expression `if .percent_real != null then (.saved_real // .saved // 0) else (.saved // 0) end` (`plugin/scripts/cheapshot-statusline.sh:32`).
7. A `case` rejects an empty or non-digit result, exiting 0 silently (`plugin/scripts/cheapshot-statusline.sh:33`). Only digits pass.
8. `short` renders the number: `%.1fM` at 1,000,000 or more, `%.1fk` at 1,000 or more, and the raw digits below 1,000 (`plugin/scripts/cheapshot-statusline.sh:12-21`).
9. It prints `cheapshot: <short> saved` and exits 0 (`plugin/scripts/cheapshot-statusline.sh:34-35`).

The output is a single stdout line. `cheapshot --ledger` writes no ledger line (`site/src/content/docs/ledger.md:157-158`), so refreshing the status line does not inflate the ledger it reports.

## Edge cases

| Input or condition | What happens | Where |
|---|---|---|
| `percent_real` present, `saved_real` missing | Falls back to `saved`; no released binary emits this shape | `plugin/scripts/cheapshot-statusline.sh:32`; noted untested at `docs/analysis/review-PR-175.md:42` |
| `saved_real` is 0 | Prints `cheapshot: 0 saved`; jq's `//` only falls through on null or false, so 0 is kept | `plugin/scripts/cheapshot-statusline.sh:32-34`; noted at `docs/analysis/review-PR-175.md:42` |
| `percent_real` is false, not null | The `!= null` test is true, so `saved_real` is used; there is no type check on the field | `plugin/scripts/cheapshot-statusline.sh:32` |
| `saved` is a float, string or negative | The digit-only `case` rejects it and nothing prints | `plugin/scripts/cheapshot-statusline.sh:33` |
| Malformed JSON, or JSON that is not an object (except `null`, where `.saved // 0` gives 0 and the line prints `cheapshot: 0 saved`) | jq fails, the result is empty, the `case` rejects it, and the script exits 0; jq's own parse error is not redirected and reaches stderr | `plugin/scripts/cheapshot-statusline.sh:32-33` |
| `jq` missing | Nothing prints and nothing says why | `plugin/scripts/cheapshot-statusline.sh:30`; the status line docs name `jq` only for the copy command, not as a runtime need (`site/src/content/docs/claude-code.md:260-284`) |
| PATH without the brew bin | Same silent nothing, because both tools are looked up on PATH | `plugin/scripts/cheapshot-statusline.sh:29-30` |
| `cheapshot` hangs | The status line blocks; there is no timeout or watchdog | `plugin/scripts/cheapshot-statusline.sh:31` |
| 999,999 | Prints `1000.0k`, not `1.0M`, because the M branch starts at 1,000,000; 999,950 rounds to `1000.0k` too | `plugin/scripts/cheapshot-statusline.sh:14-17`; the format tests stop at 999,949 (`plugin/tests/test-statusline.sh:37`) |
| `--format` with a non-numeric argument | Prints the raw string and exits 0, with `[` errors on stderr; the digit-only guard is not applied on this path | `plugin/scripts/cheapshot-statusline.sh:23-25` |
| `--format` with no argument | Prints `0` | `plugin/scripts/cheapshot-statusline.sh:24` |
| `awk` missing | The k and M branches fail; the raw branch still works | `plugin/scripts/cheapshot-statusline.sh:15`, `plugin/scripts/cheapshot-statusline.sh:17` |
| Window and scope | Fixed at seven days over the global ledger; no per-session or per-project filter | `plugin/scripts/cheapshot-statusline.sh:31` |
| Copied script | Users copy it to `~/.claude/cheapshot-statusline.sh`, so a later plugin update does not refresh their copy | `site/src/content/docs/claude-code.md:266-271` |

## Test coverage

`plugin/tests/test-statusline.sh` proves these behaviours:

- Thousands formatting: the fake binary's default ledger payload has `saved` 41200, and the test expects `cheapshot: 41.2k saved` (`plugin/tests/test-statusline.sh:11-12`, `plugin/tests/fake-bin/cheapshot:142-143`).
- `saved_real` wins when `percent_real` is present: `FAKE_SPLIT=1` returns `saved_real` 30000 and `percent_real` 79, and the test expects `cheapshot: 30.0k saved` (`plugin/tests/test-statusline.sh:16-17`, `plugin/tests/fake-bin/cheapshot:113-117`).
- The CHE-94 shape (saved_real without percent_real) falls back to `saved`: `FAKE_SPLIT=2`, expected `cheapshot: 41.2k saved` (`plugin/tests/test-statusline.sh:20-21`, `plugin/tests/fake-bin/cheapshot:119-123`).
- The script asks for a 7 day window: the fake logs argv and the test greps for the substring `--ledger --json --days 7` (`plugin/tests/test-statusline.sh:23-26`, `plugin/tests/fake-bin/cheapshot:29`).
- A missing cheapshot prints nothing and exits 0 (`plugin/tests/test-statusline.sh:28-31`).
- A cheapshot failure prints nothing and exits 0 (`plugin/tests/test-statusline.sh:33-34`).
- The format helper: 0, 999, 1000, 41200, 999949 and 1500000 map to `0`, `999`, `1.0k`, `41.2k`, `999.9k` and `1.5M` (`plugin/tests/test-statusline.sh:37-41`).

The file ends on a failure count and a non-zero exit when any case fails (`plugin/tests/test-statusline.sh:43-44`). `scripts/check-plugin.sh` runs it, so the suite is a PR gate (`scripts/check-plugin.sh:65`, `.github/workflows/ci.yml:310`).

Not covered by any test:

- `percent_real` present without `saved_real` (the jq fallback at `plugin/scripts/cheapshot-statusline.sh:32`).
- `saved_real` equal to 0.
- Malformed JSON and non-object JSON.
- `cheapshot` present but `jq` missing; the missing-binary test keeps jq and removes cheapshot (`plugin/tests/test-statusline.sh:28-31`).
- `awk` missing on the k and M branches.
- Non-numeric or missing `--format` arguments.
- The 999,950 to 999,999 rounding boundary.
- Exact argv: the log check is a substring, so an extra or reordered flag would still pass (`plugin/tests/test-statusline.sh:25`).
- A hung cheapshot.

## Follow-ups

Advisory only; nothing here changes a file.

1. Add the untested branches to `plugin/tests/test-statusline.sh`: `percent_real` without `saved_real`, `saved_real` 0, malformed JSON, and jq missing. The first two are already named as gaps in `docs/analysis/review-PR-175.md:42`.
2. Make the argv assertion exact instead of a substring, so a stray flag fails the test (`plugin/tests/test-statusline.sh:25`).
3. Decide the 999,950 to 999,999 output. `1000.0k` follows the stated threshold rule (`plugin/scripts/cheapshot-statusline.sh:14-17`) but reads oddly; either round up into the M branch or document the behaviour.
4. Put a timeout around the cheapshot call. A stuck binary currently freezes the status line (`plugin/scripts/cheapshot-statusline.sh:31`).
5. State the `jq` dependency in the status line docs. Today a user without jq sees no segment and no explanation (`plugin/scripts/cheapshot-statusline.sh:30`, `site/src/content/docs/claude-code.md:260-284`).
6. Give the copied script a way to notice plugin updates, since the copy at `~/.claude/cheapshot-statusline.sh` is frozen at the version it was copied from (`site/src/content/docs/claude-code.md:266-271`).
7. Keep the existing note that the terminal ledger text and this status line show different numbers under the same word, so users are not surprised when the two disagree (`docs/analysis/review-PR-175.md:22`, `site/src/content/docs/ledger.md:170-175`).
