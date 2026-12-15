# Plugin hooks and statusline inventory

Read-only inventory of what each cheapshot plugin hook and the statusline script does, and which
test in `plugin/tests/` covers each behaviour. Sources read in full: `plugin/hooks/hooks.json`,
`plugin/hooks/cheapshot-read.sh`, `plugin/hooks/cheapshot-warm.sh`,
`plugin/scripts/cheapshot-statusline.sh`, `plugin/tests/test-hook.sh`, `plugin/tests/test-warm.sh`,
`plugin/tests/test-statusline.sh`, and `plugin/tests/fake-bin/cheapshot`. No hook, test or fixture
was changed. Built on origin/main f9e4fb7c; reviewed against the current tree origin/main
e5a2ec19, and every file:line below is the current tree's (main added an `unset
CHEAPSHOT_READ_BUDGET` to both hooks and a test for each, which moved later lines).

## Plugin 0.2.0 update

The tables below describe the earlier revision. SessionStart now marks sessions
with prompt support. UserPromptSubmit also runs `cheapshot-pixels.sh` (60 seconds).
The 40-second masking budget leaves 20 seconds for queue operations, hashing and hook overhead.
It sends context to the model and the notice to the person. Read ignores legacy
three-field grants, redeems masked tickets and asks for `#pixels` in place of a
shell command. See `plugin/tests/test-pixels.sh` and the updated Read suite.
The earlier mask version check now applies only to the person-facing hint.

## Summary

- Three hook entry points are wired in `plugin/hooks/hooks.json`: `PreToolUse` on `Read` runs
  `cheapshot-read.sh` (timeout 120), `SessionStart` runs `cheapshot-warm.sh session` (timeout 10),
  and `UserPromptSubmit` runs `cheapshot-warm.sh prompt` (timeout 10).
- `cheapshot-read.sh` is the redaction gate: it types a Read as image, PDF or neither, runs the
  cheapshot binary under a budget, and either passes the Read, denies it with redacted text, asks
  the user about a slow PDF, or rewrites the Read to a checked copy through `updatedInput`.
- `cheapshot-warm.sh` is a throttled background warm-up that keeps Vision loaded and never blocks
  the prompt.
- `cheapshot-statusline.sh` prints one saved-tokens line from the cheapshot ledger and nothing on
  any failure.
- The tests drive every script against `plugin/tests/fake-bin/cheapshot`, a canned-JSON fake, so
  no Vision or real OCR runs. Tests select behaviour with environment variables
  (`FAKE_*`, `CHEAPSHOT_*`) and inspect the argv log (`FAKE_LOG`).
- Counts in this inventory: 93 behaviours with a covering test, across the four tables in
  "Behaviours", and 11 entries under "Behaviours with no test" (one of them, `format_name`'s
  fallback, is unreachable code rather than a real gap).

## Behaviours

### hooks.json

| Behaviour | Script | Covering test |
|---|---|---|
| `PreToolUse` `Read` runs `cheapshot-read.sh` with a 120 s timeout | `plugin/hooks/hooks.json:3-14` | `plugin/tests/test-hook.sh:1560-1562` (timeout read from hooks.json); invocation form at `plugin/tests/test-hook.sh:1111-1121` |
| `SessionStart` runs `cheapshot-warm.sh session` with a numeric timeout | `plugin/hooks/hooks.json:15-25` | `plugin/tests/test-warm.sh:280-290` |
| `UserPromptSubmit` runs `cheapshot-warm.sh prompt` with a numeric timeout | `plugin/hooks/hooks.json:26-36` | `plugin/tests/test-warm.sh:280-290` |

### cheapshot-read.sh

| Behaviour | Script | Covering test |
|---|---|---|
| A Read of a name that is neither image nor PDF passes through untouched | `plugin/hooks/cheapshot-read.sh:294-301` | `plugin/tests/test-hook.sh:54-57` |
| SVG is deliberately excluded and passes as text | `plugin/hooks/cheapshot-read.sh:293-301` | `plugin/tests/test-hook.sh:69-72` |
| Every image type the binary reads is gated (CHE-464 name list) | `plugin/hooks/cheapshot-read.sh:294-301` | `plugin/tests/test-hook.sh:58-68` |
| The extension match is case-insensitive | `plugin/hooks/cheapshot-read.sh:279` | `plugin/tests/test-hook.sh:155-160` |
| A name with no extension is sniffed for image magic bytes and gated as an image | `plugin/hooks/cheapshot-read.sh:105-120`, `:285-286` | `plugin/tests/test-hook.sh:524-602` |
| A FIFO with no extension is not opened and passes at once | `plugin/hooks/cheapshot-read.sh:106` | `plugin/tests/test-hook.sh:583-591` |
| A dotfile is treated as having no extension | `plugin/hooks/cheapshot-read.sh:278-279` | `plugin/tests/test-hook.sh:539-541` |
| Broken-install branches type the Read from raw JSON without jq (CHE-400) | `plugin/hooks/cheapshot-read.sh:131-232` | `plugin/tests/test-hook.sh:603-732` |
| jq missing: image denied in every mode, PDF denied in strict mode, passthrough honoured | `plugin/hooks/cheapshot-read.sh:234-253` | `plugin/tests/test-hook.sh:1139-1172` |
| jq failing the path parse denies an image or PDF instead of passing pixels (CHE-396) | `plugin/hooks/cheapshot-read.sh:255-267` | `plugin/tests/test-hook.sh:1902-1997` |
| A relative path is resolved against `.cwd` for both reading and printed commands | `plugin/hooks/cheapshot-read.sh:269-273`, `:769-770` | `plugin/tests/test-hook.sh:1043-1056` |
| A symlink is typed by its target: image name to PDF gets the page probe, PDF name to image keeps image rules (CHE-253, CHE-356) | `plugin/hooks/cheapshot-read.sh:329-356` | `plugin/tests/test-hook.sh:402-452`, `:453-499` |
| An older image name keeps older behaviour only when its link target is also an older name (CHE-464) | `plugin/hooks/cheapshot-read.sh:357-370` | `plugin/tests/test-hook.sh:1075-1098` |
| `CHEAPSHOT_PASSTHROUGH=1` passes the Read and records a ledger line | `plugin/hooks/cheapshot-read.sh:752-755` | `plugin/tests/test-hook.sh:162-166`, `:1167-1170` |
| Missing binary: image denied in every mode, PDF passes with one hint per session, strict denies | `plugin/hooks/cheapshot-read.sh:772-792` | `plugin/tests/test-hook.sh:168-189`, `:1123-1138` |
| A session id reaches the binary verbatim; an empty or flag-like id drops `--session` | `plugin/hooks/cheapshot-read.sh:393-401` | `plugin/tests/test-hook.sh:90-104` |
| A session id is sanitised into the once-per-session marker name | `plugin/hooks/cheapshot-read.sh:393` | `plugin/tests/test-hook.sh:1006-1009` |
| A plain (hashless) allow entry is honoured for a PDF only, consumed once, expired entries dropped | `plugin/hooks/cheapshot-read.sh:834-893` | `plugin/tests/test-hook.sh:191-206` |
| A hashed mask entry is checked against a fresh copy and the Read is rewritten to it | `plugin/hooks/cheapshot-read.sh:864-912` | `plugin/tests/test-hook.sh:208-235` |
| A mask entry is honoured only on a binary at or above 0.6.1; older entries are used up and denied | `plugin/hooks/cheapshot-read.sh:813-831` | `plugin/tests/test-hook.sh:237-272` |
| An image allow with a four-field entry rewrites the Read to a stripped copy and keeps other Read fields | `plugin/hooks/cheapshot-read.sh:794-893` | `plugin/tests/test-hook.sh:274-326` |
| A trailing-slash `TMPDIR` still deletes the expired allow copy | `plugin/hooks/cheapshot-read.sh:846-850` | `plugin/tests/test-hook.sh:328-334` |
| An allowed HEIC is rewritten to its stripped copy instead of passing the original | `plugin/hooks/cheapshot-read.sh:287-301` | `plugin/tests/test-hook.sh:336-346` |
| A plain hashless entry for an image is refused and used up, with the old-binary notice | `plugin/hooks/cheapshot-read.sh:880-886`, `:1250-1259` | `plugin/tests/test-hook.sh:348-358` |
| An allow line with no trailing newline is honoured | `plugin/hooks/cheapshot-read.sh:851` | `plugin/tests/test-hook.sh:360-367` |
| An allow entry standardised to `/tmp` matches a Read of `/private/tmp` | `plugin/hooks/cheapshot-read.sh:836-837` | `plugin/tests/test-hook.sh:369-377` |
| Every read passes `--all-rules`, and an old binary is retried once without it | `plugin/hooks/cheapshot-read.sh:916-962` | `plugin/tests/test-hook.sh:1443-1476` |
| Every read is tagged `--via read_hook` for the ledger | `plugin/hooks/cheapshot-read.sh:938` | `plugin/tests/test-hook.sh:116-124` |
| Unknown `--via`, `--all-rules` or `--session` are dropped one at a time on the binary's exact refusal | `plugin/hooks/cheapshot-read.sh:932-962` | `plugin/tests/test-hook.sh:105-145` |
| A path starting with `-` is read after `--`, and printed commands spell it absolute | `plugin/hooks/cheapshot-read.sh:763-770` | `plugin/tests/test-hook.sh:1011-1036`, `:1182-1186` |
| The hook keeps its own 30 s budget, kills the binary and its children, and never lets a timeout become a silent pass | `plugin/hooks/cheapshot-read.sh:59-76`, `:435-506` | `plugin/tests/test-hook.sh:1482-1680`, kill tree at `:1571-1579` |
| A PDF gets the longer 100 s budget | `plugin/hooks/cheapshot-read.sh:66-69`, `:387` | `plugin/tests/test-hook.sh:1564-1570` |
| A Read that arrives during a warm-up waits for it, within the budget and never past the watchdog | `plugin/hooks/cheapshot-read.sh:78-92`, `:964-986` | `plugin/tests/test-hook.sh:2039-2119` |
| A PDF with no pages is probed for its page count; over 20 pages it passes with a hint, or denies in strict mode | `plugin/hooks/cheapshot-read.sh:988-1017` | `plugin/tests/test-hook.sh:385-400` |
| Read `pages` are forwarded to the binary as `--pages` | `plugin/hooks/cheapshot-read.sh:1019-1023` | `plugin/tests/test-hook.sh:379-383` |
| Unreadable or non-array output fails closed for an image, and a jq error denies instead of passing pixels | `plugin/hooks/cheapshot-read.sh:1028-1055` | `plugin/tests/test-hook.sh:747-762`, `:1933-1961` |
| The mask command is named only for a binary at or above 0.6.1, with semver rules and build metadata ignored | `plugin/hooks/cheapshot-read.sh:1057-1068`, `:813-820` | `plugin/tests/test-hook.sh:1348-1441` |
| OCR status and result shape classify each result as ok, retried, thin, blank, blank_retried, legacy, unknown, pdf or bad | `plugin/hooks/cheapshot-read.sh:1074-1137` | `plugin/tests/test-hook.sh:763-999`, `:1259-1346` |
| A blank photo result passes through with no decision and a `no_text` ledger line | `plugin/hooks/cheapshot-read.sh:1139-1162` | `plugin/tests/test-hook.sh:764-801` |
| A no-text result on a newly gated type is denied, not passed as raw bytes (CHE-464) | `plugin/hooks/cheapshot-read.sh:1143-1156` | `plugin/tests/test-hook.sh:802-823`, `:825-835` |
| Empty text that is not a photo is denied in every mode with allow and mask remedies | `plugin/hooks/cheapshot-read.sh:1163-1205` | `plugin/tests/test-hook.sh:837-999` |
| An image-named link to an empty text file is denied with the read-it-by-name wording | `plugin/hooks/cheapshot-read.sh:1167-1175` | `plugin/tests/test-hook.sh:500-514` |
| A retried or thin read still delivers redacted text, flagged that lines may be missing | `plugin/hooks/cheapshot-read.sh:1208-1217` | `plugin/tests/test-hook.sh:873-924` |
| The model line names mask (new binary) or asks the user (PDF or old binary); the user line opens with a success word and carries allow | `plugin/hooks/cheapshot-read.sh:1218-1268` | `plugin/tests/test-hook.sh:74-153`, `:1191-1208` |
| The deny that carries redacted text fails closed when jq fails, and never puts text on an argument list | `plugin/hooks/cheapshot-read.sh:1270-1284` | `plugin/tests/test-hook.sh:1871-1901` |
| The binary's first stderr line is redacted, capped at 300 characters and withheld when over 4096 or unredactable (CHE-240, CHE-331) | `plugin/hooks/cheapshot-read.sh:640-669` | `plugin/tests/test-hook.sh:1786-2037` |
| A broken rules file named by `CHEAPSHOT_RULES` denies in every mode | `plugin/hooks/cheapshot-read.sh:675-678` | `plugin/tests/test-hook.sh:1210-1216`, `:1477-1480` |
| A missing file is let through so the Read reports it (its `note error` ledger line is not asserted; see below) | `plugin/hooks/cheapshot-read.sh:679-688` | `plugin/tests/test-hook.sh:1037-1042` |
| The hook unsets `CHEAPSHOT_READ_BUDGET`, so the binary never gets a read budget past the 30 s watchdog | `plugin/hooks/cheapshot-read.sh:60-63` | `plugin/tests/test-hook.sh:2121-2128` |
| A binary's own Vision timeout on an image keeps the deny but gives the timeout remedy | `plugin/hooks/cheapshot-read.sh:701-709` | `plugin/tests/test-hook.sh:1682-1735` |
| An image over the band limit is denied with the size limit and crop/allow remedies | `plugin/hooks/cheapshot-read.sh:710-716`, `:541-554` | `plugin/tests/test-hook.sh:1737-1784` |
| A newly gated name that will not decode points the user at the `--text` route | `plugin/hooks/cheapshot-read.sh:717-727` | `plugin/tests/test-hook.sh:1061-1074` |
| A generic image failure is denied with reinstall and allow advice | `plugin/hooks/cheapshot-read.sh:728-733` | `plugin/tests/test-hook.sh:733-739` |
| Strict mode denies a failed PDF | `plugin/hooks/cheapshot-read.sh:734-736` | `plugin/tests/test-hook.sh:1123-1138` |
| No temp file plus `CHEAPSHOT_RULES` set denies a failed PDF (CHE-134) | `plugin/hooks/cheapshot-read.sh:737-744` | `plugin/tests/test-hook.sh:1218-1257` |
| A failed PDF outside strict mode passes with a visible hint and an error ledger line | `plugin/hooks/cheapshot-read.sh:745-748` | `plugin/tests/test-hook.sh:740-745`, `:759-762` |
| Pass-throughs and failures are recorded as zero-token ledger lines | `plugin/hooks/cheapshot-read.sh:617-620` | `plugin/tests/test-hook.sh:166`, `:198`, `:745`, `:782`, `:995` |
| Old `cheapshot-read.*` folders are swept on every run | `plugin/hooks/cheapshot-read.sh:389-392` | `plugin/tests/test-hook.sh:320-326` |
| The binary's Vision timeout lines are matched exactly for the path the hook passed (CHE-144) | `plugin/hooks/cheapshot-read.sh:517-535` | `plugin/tests/test-hook.sh:1622-1671` |
| The timeout path asks a yes/no question naming the real format, or denies in strict mode | `plugin/hooks/cheapshot-read.sh:558-563`, `:579-613` | `plugin/tests/test-hook.sh:1531-1554`, `:1492-1501` |
| Allow hints for a `.pdf` name that links elsewhere name the image itself or the text target | `plugin/hooks/cheapshot-read.sh:377-386` | `plugin/tests/test-hook.sh:473-494`, `:548-551`, `:559-568` |
| Printed allow and mask commands are shell-quoted so spaces and U+202F survive a paste | `plugin/hooks/cheapshot-read.sh:373` | `plugin/tests/test-hook.sh:981-991`, `:1191-1208` |

### cheapshot-warm.sh

| Behaviour | Script | Covering test |
|---|---|---|
| A prompt with no image starts one background `cheapshot warm`, writes the stamp and keeps the folder 0700 | `plugin/hooks/cheapshot-warm.sh:60-97` | `plugin/tests/test-warm.sh:41-52` |
| A second warm-up inside 90 s is skipped | `plugin/hooks/cheapshot-warm.sh:60`, `:67-74` | `plugin/tests/test-warm.sh:54-57` |
| A stamp older than 90 s warms again | `plugin/hooks/cheapshot-warm.sh:73` | `plugin/tests/test-warm.sh:59-63` |
| A future, garbage or leading-zero stamp is treated as stale | `plugin/hooks/cheapshot-warm.sh:69-74` | `plugin/tests/test-warm.sh:65-69`, `:71-76`, `:139-144` |
| A prompt holding an image placeholder is skipped and leaves the stamp alone | `plugin/hooks/cheapshot-warm.sh:48-50` | `plugin/tests/test-warm.sh:78-83` |
| A T3 attachment line counts as an image | `plugin/hooks/cheapshot-warm.sh:49` | `plugin/tests/test-warm.sh:85-89` |
| A prompt naming an image or PDF file by extension is skipped, any case | `plugin/hooks/cheapshot-warm.sh:51-54` | `plugin/tests/test-warm.sh:91-97` |
| Session start warms and shares the throttle with prompts; it does not check for images | `plugin/hooks/cheapshot-warm.sh:48-55` | `plugin/tests/test-warm.sh:99-112` |
| The hook returns at once while the binary runs | `plugin/hooks/cheapshot-warm.sh:87-97` | `plugin/tests/test-warm.sh:114-119` |
| A failing warm-up is silent and removes the stamp so the next prompt retries | `plugin/hooks/cheapshot-warm.sh:91-95`, `:98` | `plugin/tests/test-warm.sh:121-137` |
| An unwritable stamp skips the run silently | `plugin/hooks/cheapshot-warm.sh:77` | `plugin/tests/test-warm.sh:158-163` |
| `CHEAPSHOT_NO_WARM=1` turns the warm-up off | `plugin/hooks/cheapshot-warm.sh:46` | `plugin/tests/test-warm.sh:146-150` |
| `CHEAPSHOT_PASSTHROUGH=1` turns the warm-up off | `plugin/hooks/cheapshot-warm.sh:47` | `plugin/tests/test-warm.sh:152-156` |
| No cheapshot on PATH means no warm-up, no output, no stamp | `plugin/hooks/cheapshot-warm.sh:56` | `plugin/tests/test-warm.sh:165-168` |
| A stamp folder that is a symlink is never written through | `plugin/hooks/cheapshot-warm.sh:63-65` | `plugin/tests/test-warm.sh:170-176` |
| A binary that knows `warm` runs once, with no arguments, from the private stamp folder | `plugin/hooks/cheapshot-warm.sh:87-90` | `plugin/tests/test-warm.sh:207-213` |
| An older binary falls back to `--json --no-ledger` on the bundled PNG | `plugin/hooks/cheapshot-warm.sh:91-95` | `plugin/tests/test-warm.sh:215-222` |
| An older binary whose fallback read fails removes the stamp | `plugin/hooks/cheapshot-warm.sh:94` | `plugin/tests/test-warm.sh:224-229` |
| `cheapshot warm` exit 3 removes the stamp and does not run the fallback | `plugin/hooks/cheapshot-warm.sh:92-93` | `plugin/tests/test-warm.sh:231-238` |
| `warm.pid` holds `<pid> <epoch>` while the run is live and is removed only by the run that owns it | `plugin/hooks/cheapshot-warm.sh:88-96` | `plugin/tests/test-warm.sh:240-267` |
| `CHEAPSHOT_READ_BUDGET` is unset for both `cheapshot warm` and the older-binary fallback read | `plugin/hooks/cheapshot-warm.sh:41-44` | `plugin/tests/test-warm.sh:269-278` |
| The warm-up script is executable and wired to both events in hooks.json | `plugin/hooks/cheapshot-warm.sh:1`, `plugin/hooks/hooks.json:15-36` | `plugin/tests/test-warm.sh:280-291` |

### cheapshot-statusline.sh

| Behaviour | Script | Covering test |
|---|---|---|
| The status line prints `<n> saved` from the ledger and formats thousands with one decimal | `plugin/scripts/cheapshot-statusline.sh:12-21`, `:31-34` | `plugin/tests/test-statusline.sh:11-12` |
| It shows `saved_real` only when `percent_real` is also present, otherwise `saved` | `plugin/scripts/cheapshot-statusline.sh:32` | `plugin/tests/test-statusline.sh:16-21` |
| It asks the ledger for a 7 day window | `plugin/scripts/cheapshot-statusline.sh:31` | `plugin/tests/test-statusline.sh:23-26` |
| A missing binary prints nothing and exits 0 | `plugin/scripts/cheapshot-statusline.sh:29` | `plugin/tests/test-statusline.sh:28-31` |
| A failing ledger call prints nothing and exits 0 | `plugin/scripts/cheapshot-statusline.sh:31` | `plugin/tests/test-statusline.sh:33-34` |
| `--format N` prints the short form and exits, for tests | `plugin/scripts/cheapshot-statusline.sh:23-26` | `plugin/tests/test-statusline.sh:36-41` |

## Behaviours with no test

- `ask()` fallback when jq fails while writing the question (`plugin/hooks/cheapshot-read.sh:427-433`).
  The tests exercise the `deny()` fallback (`plugin/tests/test-hook.sh:1857-1870`) but the jq fake
  there fails only on `permissionDecision: "deny"`, so the `ask` fallback never fires.
- `format_name` default branch returning `file` (`plugin/hooks/cheapshot-read.sh:561`). Not a
  real gap: the only caller is the timeout ask (`plugin/hooks/cheapshot-read.sh:596`, `:609`),
  which runs only when `pdf_name` is set, and `pdf_name` needs the `.pdf` extension
  (`plugin/hooks/cheapshot-read.sh:372`), so `format_name` always prints PDF there. Every branch
  but `pdf` is unreachable today; the tests pin the PDF question (`plugin/tests/test-hook.sh:1497`).
- `note()` when an older binary rejects `--note-passthrough` with exit 2
  (`plugin/hooks/cheapshot-read.sh:617-620`). The fake accepts the flag unconditionally.
- The `over_cap` ledger line for a PDF over the page cap (`plugin/hooks/cheapshot-read.sh:1012`).
  Tests check the hint and the probe but never grep `--note-passthrough over_cap`.
- The `note error` ledger line in the missing-file branch (`plugin/hooks/cheapshot-read.sh:687`).
  Tests assert the Read runs but do not assert the ledger line for that branch.
- The `raw_strings` tr or grep error fallback that prints `\u` and fails closed
  (`plugin/hooks/cheapshot-read.sh:138-140`). Tests cover undecodable names but not a failing `tr`
  or `grep` on PATH.
- `mask_binary_ok`'s documented gap: it asks the `cheapshot` first on PATH, not the binary that
  wrote the mask entry (`plugin/hooks/cheapshot-read.sh:829-831`). No test uses a PATH binary that
  differs from the entry's writer.
- The statusline jq-missing branch (`plugin/scripts/cheapshot-statusline.sh:30`). The missing-binary
  test keeps a jq symlink on PATH, so jq is always present.
- The statusline non-numeric `saved` guard (`plugin/scripts/cheapshot-statusline.sh:33`). No test
  feeds a ledger reply whose `saved` is a string, null or missing.
- The statusline stdin drain (`plugin/scripts/cheapshot-statusline.sh:28`). It is exercised because
  every test pipes JSON in, but no assertion depends on it.
- The warm-up `warm.pid` write failure being silenced (`plugin/hooks/cheapshot-warm.sh:89`). No
  test makes the pid file unwritable.

## Follow-ups

1. Add a `jq` stub that fails only the ask filter and assert the fixed ask reply, closing the
   `ask()` fallback gap.
2. Feed the statusline a ledger reply with a non-numeric or missing `saved` and assert no output
   and exit 0.
3. Add a `cheapshot` stub that exits 2 on `--note-passthrough`, and assert the hook still returns
   the redaction result and exit 0.
4. Assert `--note-passthrough over_cap` on the over-20-page PDF hint path, and
   `--note-passthrough error` on the missing-file path.
5. Pin the warm-up hook timeouts at 10 in `test-warm.sh` rather than only checking that they are
   numeric (`plugin/tests/test-warm.sh:285`). The `PreToolUse` timeout is already pinned at 120
   (`plugin/tests/test-hook.sh:1562`).
6. Cover the statusline jq-missing branch with a PATH that has `cheapshot` but no `jq`.
7. Consider a test where the `cheapshot` on PATH reports a different version from the one that
   wrote the mask entry, to document the `mask_binary_ok` known limit.
