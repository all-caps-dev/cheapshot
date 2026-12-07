# Notes: Runner.swift control flow, stage by stage

Read-only analysis of `Sources/CheapshotCLI/Runner.swift`, written at origin/main a63fa96d and
checked in review against the current tree, origin/main e5a2ec19: nothing under
`Sources/CheapshotCLI/` changed between the two (the read-budget change in #231 is in
`Sources/CheapshotCore/OCR/`), so every line number holds at both. No source file was changed. Every claim below cites a file:line in this tree; the parser behaviour it depends on
is cited from `Sources/CheapshotCLI/Options.swift`, and the lanes that live outside Runner.swift
are named where the runner hands off.

## Summary

`CLI.run` is a single async entry point that never throws: it converts every failure into an
`Int32` exit code (`Runner.swift:7`). It has four gates in order: a `warm` short-circuit before
parsing (`Runner.swift:9`), argument parsing (`Runner.swift:11`), a first dispatch of commands that
must work even when the rules file is broken (`Runner.swift:16`), and redactor construction
(`Runner.swift:30`) before the second dispatch (`Runner.swift:34`). The two dispatches are split on
purpose: help, version, ledger, allow, note-passthrough and list-rules never build a redactor, so a
bad `--rules` file must not stop them (the comment at `Runner.swift:15` names help, version and the
ledger; list-rules reports a bad file itself with exit 2, `Runner.swift:121`).

The exit code is produced by the lane, not by a central handler: each branch returns its own
`Int32`, and the failure paths are scattered through the lane functions. Four codes are in use:
0 for success, 1 for a failed run, 2 for a usage or setup error, and 3 in three lanes with a
lane-specific meaning: the clipboard lane's "nothing written, a retry may work"
(`Runner.swift:790`-`796`), the redact lane's "an input was refused"
(`Sources/CheapshotCLI/RedactCommand.swift:224`-`227`), and the warm lane's "warm-up failed"
(`Sources/CheapshotCLI/Warm.swift:21`). One
`preconditionFailure` sits on the second dispatch (`Runner.swift:35`); it is unreachable if the
first dispatch is exhaustive, and it crashes rather than returning a code.

## Stages

### Stage 1: entry and the `warm` bypass

`CLI.run(arguments:io:)` takes the argument vector and a `CLIIO` (`Runner.swift:7`). Before any
parsing, it compares `arguments.first` to `"warm"` and, on a match, delegates to
`Warm.run(arguments: Array(arguments.dropFirst()), io: io)` and returns that result directly
(`Runner.swift:9`). The comment states `warm` takes no options and no path, so it skips the parser
(`Runner.swift:8`). Consequence: `cheapshot warm --help` is handled by `Warm`, not by the help
branch: `Warm.run` refuses any argument with a "try: cheapshot --help" hint and exit 2
(`Sources/CheapshotCLI/Warm.swift:16`-`18`), and exits 0 when warm or 3 when the warm-up fails
(`Sources/CheapshotCLI/Warm.swift:20`-`21`).

### Stage 2: argument parse

`Options.parse(arguments)` is called inside a `do` (`Runner.swift:11`). A `UsageError` is caught and
printed with the `try: cheapshot --help` hint, returning 2 (`Runner.swift:12`); any other error is
printed and returns 2 (`Runner.swift:13`). The parse itself is a token loop in `Options.swift`
(`Options.swift:180`): `--` ends option parsing (`Options.swift:182`), `-h`/`--help` and an empty
argument vector select `.help` (`Options.swift:183`), `--version` selects `.version`
(`Options.swift:184`), and the subcommand words `allow`, `mask`, `redact` and `--note-passthrough`
are recognised before the general flag loop (`Options.swift:185`-`199`). `parseMask` refuses unknown
options and requires exactly one image (`Options.swift:165`-`175`), and `parseRedact` refuses a set
of flags outright (`Options.swift:512`).

Exit here: 2 on any parse error (`Runner.swift:12`-`13`).

### Stage 3: first dispatch, commands that never redact

`opts.command` is switched (`Runner.swift:16`). These branches return before a redactor exists:

- `.help` prints `Output.usage()` and returns 0 (`Runner.swift:17`).
- `.version` prints the version and returns 0 (`Runner.swift:18`).
- `.ledger` calls `runLedger` and returns its code (`Runner.swift:19`-`20`).
- `.allow(path:)` calls `runAllow` and returns its code (`Runner.swift:21`).
- `.notePassthrough(reason:)` records the entry and returns 0 (`Runner.swift:22`-`24`).
- `default: break` falls through for every other command (`Runner.swift:25`).

`--list-rules` falls through that switch's `default` and is caught by a separate `if case`
right after it (`Runner.swift:28`); `runListRules` is called and its code returned, still before
any redactor is built.

### Stage 4: redactor construction

`makeRedactor(opts, io)` runs inside a `do` (`Runner.swift:31`). A throw is printed and returns 2
(`Runner.swift:32`). `makeRedactor` returns `(nil, nil)` when `--raw` is set (`Runner.swift:84`),
otherwise it resolves the rule selection (`Runner.swift:85`), and when a built-in rule was switched
off it prints a notice and returns a `RulesMark` (`Runner.swift:86`-`90`). The rules source is
`Pipeline.rulesSource` (`Runner.swift:109`), and the toggle policy is `--all-rules` or `mask`
(`Runner.swift:102`-`106`).

Exit here: 2 when the rules file or preset cannot be loaded (`Runner.swift:32`).

### Stage 5: second dispatch and lane entry

The second switch (`Runner.swift:34`) begins with a `preconditionFailure` for the six commands
already handled (`Runner.swift:35`). The remaining branches and their lane functions:

| Command | Runner entry | Lane function |
|---|---|---|
| `.mask` | `Runner.swift:36` | `runMask` (`Runner.swift:521`) |
| `.text` | `Runner.swift:37` | `runText` (`Runner.swift:598`) |
| `.video` | `Runner.swift:38` | `runVideo` (`Runner.swift:991`), awaited |
| `.files` | `Runner.swift:39` | `runImages` (`Runner.swift:639`) |
| `.newest` | `Runner.swift:40` | `runNewest` (`Runner.swift:53`) then `runImages` |
| `.cleanshot` | `Runner.swift:41` | `runNewest` with `cleanshotDir` (`Runner.swift:1052`) |
| `.clipboard` | `Runner.swift:42`-`45` | `runClipboard` (`Runner.swift:797`) |
| `.redact` | `Runner.swift:47` | `runRedact` (`Sources/CheapshotCLI/RedactCommand.swift:93`) |

The clipboard branch guards a nil redactor and returns 2, because the parser refuses `--raw` with
`--clipboard` (`Runner.swift:43`-`44`). The redact branch substitutes an empty `Redactor` for a nil
one (`Runner.swift:47`); its comment says `--raw` is refused by the parser and an empty redactor is
refused in `runRedact` (`Runner.swift:46`), which it is: a redactor with no rules or a rule that
did not compile exits 2 (`Sources/CheapshotCLI/RedactCommand.swift:96`-`98`). A finished batch
exits 3 when any input was refused, else 1 when any failed, else 0
(`Sources/CheapshotCLI/RedactCommand.swift:221`-`229`).

### Stage 6: lane internals

#### `runNewest` (`Runner.swift:53`-`69`)

It lists the directory (`Runner.swift:55`); a read error is printed and returns 1, with a JSON error
object when `--json` is set (`Runner.swift:56`-`61`). An empty result is also 1, with its own
message (`Runner.swift:62`-`67`). Otherwise it delegates to `runImages` and returns its code
(`Runner.swift:68`).

#### `runListRules` (`Runner.swift:118`-`153`)

A rule-selection failure prints and returns 2 (`Runner.swift:120`-`121`). The JSON branch emits and
returns 0 on success or 1 when serialization fails (`Runner.swift:138`). The text branch prints the
table and returns 0 (`Runner.swift:151`-`152`).

#### `runAllow` (`Runner.swift:354`-`395`)

It requires an interactive terminal and returns 2 otherwise (`Runner.swift:358`-`361`). A path whose
extension is not a stripped image type takes the plain entry path (`Runner.swift:362`-`366`). For an
image it builds a metadata-free PNG (`Runner.swift:373`-`375`), refuses a bad private directory
(`Runner.swift:381`), sweeps stale copies (`Runner.swift:382`), writes the private file
(`Runner.swift:383`-`385`), hashes it (`Runner.swift:386`), and writes the allow entry
(`Runner.swift:387`-`390`). Success prints and returns 0 (`Runner.swift:391`-`394`). Any failure in
that chain returns 1 (`Runner.swift:375`, `381`, `384`, `387`-`389`).

#### `runMask` (`Runner.swift:521`-`594`)

Its local `fail` prints and returns 1, adding a JSON error object when `--json` is set
(`Runner.swift:522`-`526`). Missing file and PDF input fail through it (`Runner.swift:527`-`528`).
Decode failure (`Runner.swift:533`) and masker failure (`Runner.swift:534`-`535`) also fail. The
destination is `--out` or a scratch path (`Runner.swift:537`), and `--out` equal to the source is
refused (`Runner.swift:538`-`540`). For the default folder it creates and checks the private
directory and sweeps stale copies (`Runner.swift:546`-`552`). The PNG is written with
`writePrivateFile` (`Runner.swift:562`-`564`). The allow entry is written for the masked copy
(`Runner.swift:571`-`574`). JSON is emitted or the run returns 1 (`Runner.swift:578`-`585`); the text
path prints and returns 0 (`Runner.swift:586`-`593`).

#### `runText` (`Runner.swift:598`-`635`)

Stdin is read through `io.readStdinData` and decoded like a file (`Runner.swift:600`-`610`) or through
`io.readStdin` when no data seam is set (`Runner.swift:611`-`612`). A file is read and decoded
(`Runner.swift:614`-`621`). A read failure emits a JSON error when asked and returns 1
(`Runner.swift:605`-`608`, `616`-`618`). Markup is detected for a named file (`Runner.swift:624`),
the text is redacted (`Runner.swift:625`), JSON is emitted or 1 is returned on emit failure
(`Runner.swift:627`-`629`), plain text is printed (`Runner.swift:630`-`632`), and the run returns 0
(`Runner.swift:634`).

#### `runImages` (`Runner.swift:639`-`738`)

A `--pages` value on any non-PDF input returns 2 (`Runner.swift:641`-`644`). The loop over paths
(`Runner.swift:651`) counts missing files as failures and continues (`Runner.swift:652`-`657`), then
dispatches each input through `Pipeline.kind` and `Pipeline.read` (`Runner.swift:662`-`666`). The two
specific read errors and any other error are recorded per file and the loop continues
(`Runner.swift:667`-`680`). PDF, image and text results each append their JSON entry and print when
not in JSON mode (`Runner.swift:681`-`712`). A JSON emit failure returns 1 (`Runner.swift:717`).
Ledger entries are recorded (`Runner.swift:720`), stats are printed when asked (`Runner.swift:721`-
`736`), and the run returns 1 when any file failed, else 0 (`Runner.swift:737`).

#### `runVideo` (`Runner.swift:991`-`1034`)

A missing file returns 1 (`Runner.swift:993`-`997`). The transcriber is built and awaited
(`Runner.swift:998`-`1000`); a throw returns 1 (`Runner.swift:1001`-`1005`). Zero frames returns 1
(`Runner.swift:1006`-`1010`). The body is assembled (`Runner.swift:1012`-`1013`), JSON is emitted or
the run returns 1 on emit failure (`Runner.swift:1015`-`1021`), plain text is printed
(`Runner.swift:1022`-`1024`), the ledger entry is recorded (`Runner.swift:1025`), stats are printed
(`Runner.swift:1026`-`1032`), and the run returns 0 (`Runner.swift:1033`).

#### `runClipboard` (`Runner.swift:797`-`979`)

Its `fail` helper prints and returns a caller-chosen code, default 1 (`Runner.swift:799`-`808`). The
documented exit contract is 0 for a read and optional write, 1 for nothing written, and 3 for
nothing written where a retry may work (`Runner.swift:790`-`796`). A missing clipboard support seam
returns 1 (`Runner.swift:809`). The change count is captured before any read (`Runner.swift:812`) and
checked again after the file reads (`Runner.swift:830`-`835`). More than one copied file returns 1
(`Runner.swift:836`-`838`), and a file item that no longer resolves returns 1 (`Runner.swift:839`-
`842`). The copied-file branch reads a PDF (`Runner.swift:851`-`865`) or an image
(`Runner.swift:866`-`886`); the image-bytes branch reads the clipboard image (`Runner.swift:887`-
`904`); no image returns 1 (`Runner.swift:905`-`907`). The read is recorded to the ledger
(`Runner.swift:910`), and blank text returns its recorded code, which is 1 or 3 depending on whether
the image was retried (`Runner.swift:917`, `883`, `902`). With `--clipboard-out`, a load failure
returns 1 (`Runner.swift:929`-`930`), an unconfirmed mask returns 3 (`Runner.swift:934`-`938`), any
other masker error returns 1 (`Runner.swift:939`-`943`), an encode failure returns 1
(`Runner.swift:944`-`945`), a JSON build failure returns 1 (`Runner.swift:955`-`959`), a clipboard
change returns 1 (`Runner.swift:960`-`962`), and a failed replace returns 1 (`Runner.swift:964`-
`966`). Once the replace succeeds the run prints and returns 0 (`Runner.swift:967`-`971`). Without
`--clipboard-out`, JSON emit failure returns 1 and success returns 0 (`Runner.swift:973`-`978`).

## Exit paths

| Code | Meaning | Producing sites |
|---|---|---|
| 0 | success | help `Runner.swift:17`; version `Runner.swift:18`; note-passthrough `Runner.swift:24`; ledger success `Runner.swift:264`, `286`, `323`; allow success `Runner.swift:365`, `394`; list-rules `Runner.swift:138`, `152`; mask `Runner.swift:593`; text `Runner.swift:634`; video `Runner.swift:1033`; images with no failure `Runner.swift:737`; clipboard `Runner.swift:971`, `978` |
| 1 | failed run | ledger catch `Runner.swift:324`; allow failures `Runner.swift:363`, `375`, `381`, `384`, `387`-`389`; list-rules emit failure `Runner.swift:138`; newest `Runner.swift:60`, `66`; mask `Runner.swift:525`, emit failure `Runner.swift:585`; text `Runner.swift:608`, `618`, `629`; video `Runner.swift:996`, `1004`, `1009`, `1021`; images emit failure or any failed file `Runner.swift:717`, `737`; clipboard default `Runner.swift:799`-`808` and its listed sites |
| 2 | usage or setup error | parse `Runner.swift:12`-`13`; redactor setup `Runner.swift:32`; allow not interactive `Runner.swift:360`; list-rules load failure `Runner.swift:121`; images `--pages` misuse `Runner.swift:643`; clipboard nil redactor `Runner.swift:44`; redact empty redactor `RedactCommand.swift:96`-`98`; warm given any argument `Warm.swift:16`-`18` |
| 3 | lane-specific | clipboard (nothing written, retry may work): blank after retry `Runner.swift:883`, `902`, and unconfirmed mask `Runner.swift:938`; redact (an input was refused) `RedactCommand.swift:227`; warm (warm-up failed) `Warm.swift:21` |
| crash | unreachable second dispatch | `preconditionFailure` `Runner.swift:35` |

Two side channels do not affect the exit code: a ledger write failure is printed and swallowed
(`Runner.swift:252`), and a `--stats` line is printed to stderr when asked
(`Runner.swift:633`, `721`-`736`, `1026`-`1032`, `912`-`914`). It is not limited to clean runs:
the image lane prints it even when some inputs failed, and the clipboard lane prints it before
the blank-text check that can still exit 1 or 3 (`Runner.swift:912`-`917`).

## Open questions

1. Is the `?? Redactor()` fallback for `mask` reachable? `makeRedactor` returns nil only for `--raw`
   (`Runner.swift:84`), and `parseMask` never accepts `--raw`, treating it as an unknown option
   (`Options.swift:165`-`166`), so the fallback at `Runner.swift:36` appears defensive only.
2. `cheapshot warm --help` bypasses the parser entirely (`Runner.swift:9`), so the full help text is
   not shown for that form; `Warm.run` exits 2 with a pointer to `cheapshot --help`
   (`Sources/CheapshotCLI/Warm.swift:16`-`18`). That looks intended: `warm` takes no arguments so
   nothing can point it at a user's file (`Sources/CheapshotCLI/Warm.swift:4`-`6`).
3. Resolved in review: the `.redact` lane's empty-redactor refusal is exit 2 in `runRedact`
   (`Sources/CheapshotCLI/RedactCommand.swift:96`-`98`), as the comment at `Runner.swift:46` says.
4. The second switch (`Runner.swift:34`-`48`) has no `default`, so Swift's exhaustiveness check
   already forces any new `Command` case to be handled there; a missed case fails to compile, not
   at run time. The one run-time hazard is the reverse: a case listed on the `preconditionFailure`
   line (`Runner.swift:35`) that the first switch (`Runner.swift:16`-`26`) or the `listRules` check
   (`Runner.swift:28`) stops returning for would crash instead of exiting. A `default` returning 2
   would remove the compiler check, so it is not an improvement.
5. Exit code 3 means a different thing in each lane that uses it: clipboard "retry may work"
   (`Runner.swift:790`-`796`), redact "an input was refused"
   (`Sources/CheapshotCLI/RedactCommand.swift:224`-`227`), warm "warm-up failed"
   (`Sources/CheapshotCLI/Warm.swift:6`-`8`). Callers must read 3 per command; is that documented
   for script authors in one place?
6. `runImages` returns 1 when any input failed (`Runner.swift:737`) but still emits the successful
   results (`Runner.swift:717`), so a partial run has a nonzero code and a payload. Is that the
   intended contract for callers that treat a nonzero exit as "no results"?
