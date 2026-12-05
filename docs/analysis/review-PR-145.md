# Review: PR #145 (CHE-252), refuse a text file over 50 MB

Commit reviewed: `c015b3b` (squash of PR #145, merged to main). Current tree at
`e6b98f94`. Advisory review only; no source or test file was changed.

Line citations for `Pipeline.swift` and `PipelineTests.swift` are at `c015b3b`. On
`e6b98f94` CHE-253 (PR #141) added ten lines to `Pipeline.kind(ofPath:)`, so
`Pipeline.swift` lines from 670 on sit ten lines lower there (the read is at 745-747),
and CHE-253's tests put the CHE-252 tests 75 lines lower in `PipelineTests.swift`.
`Runner.swift`, `RunnerTests.swift`, `use.md` and `CHANGELOG.md` citations are at
`e6b98f94`.

TLDR: the 50 MB boundary, the bounded read, the symlink sizing, the FIFO refusal and
the read-error path are correct, and the refusal message and exit code match the docs.
The gaps are narrow: the stat-only refusal of a file that shrinks, a character device
the guard does not name, a FIFO refusal worded differently under `--no-text-files`,
and missing tests for sockets, directories, growing files and the CLI side of the
FIFO refusal.

## Summary

PR #145 adds a size gate to the text file lane. `Pipeline.readTextFile` resolves a
symlink, reads the target's size from `FileManager.attributesOfItem`, and throws
`ReadError.textTooLarge` when the size exceeds `Pipeline.textFileLimit`
(`Sources/CheapshotCore/Pipeline/Pipeline.swift:708`, `Pipeline.swift:720-731`). It
then opens the file with `FileHandle` and reads at most `textFileLimit + 1` bytes, so
a file that grows after the stat, or a device that reports size 0, still stops one
byte past the cap (`Pipeline.swift:735-738`). A FIFO or socket, or a link to one, is
refused as `ReadError.notAFile` before the open, because opening a FIFO waits for a
writer (`Pipeline.swift:726-729`). The CLI turns any of these into a per-file error
entry and stderr line and exits 1 (`Sources/CheapshotCLI/Runner.swift:633-637`,
`Runner.swift:696`). `--text` is untouched and uncapped (`Runner.swift:574`).

The read at `Pipeline.swift:737` is
`try? handle.read(upToCount: textFileLimit + 1) ?? Data()`. `try?` covers the whole
expression to its right, so a read that throws gives nil and the `else` throws
`unreadableText`; `?? Data()` only covers a nil return from `read` at end of file.
Measured on `e6b98f94`: a directory named `notes.txt` prints `cannot read text` and
exits 1, the same result main gave before the change.

The over-cap refusal is what the task asked for, and the boundary is right: a file of
exactly `50 * 1024 * 1024` bytes is read (`Tests/CheapshotCoreTests/PipelineTests.swift:527`),
one byte over is refused (`PipelineTests.swift:503`), and the message rounds up so a
file one byte over the cap never reads as the cap's own size
(`PipelineTests.swift:568`, message at `Pipeline.swift:303-307`). The message and the
exit code match the docs: `site/src/content/docs/use.md:59-60` says the refusal is
`text file too large` with exit 1 and points at `cheapshot --text`, which is the
literal string at `Pipeline.swift:307` and the exit at `Runner.swift:696`. Nothing
here redacts less than main: an over-cap file is refused whole, never truncated, so no
partial redaction can reach the model.

## Correctness risks

1. **The stat decision is final, so a file that shrinks is still refused**
   (`Pipeline.swift:730-731`). A file over the cap at stat time that drops under the
   cap before the read is refused anyway, because only the stat size gates that path.
   This is safe for memory (it can only refuse more) but is a false positive. The
   bounded read at `Pipeline.swift:737-738` protects against a symlink retargeted to
   a larger regular file between the resolve at `Pipeline.swift:720` and the open at
   `Pipeline.swift:735`. It does not protect against a retarget, or a replaced
   target, that is a FIFO: the `S_IFIFO`/`S_IFSOCK` check at `Pipeline.swift:727`
   has already passed, and the blocking open at `Pipeline.swift:735` waits for a
   writer, the hang this PR exists to prevent. This needs a race with a local writer,
   so it is narrow; opening with `O_NONBLOCK` and running `fstat` on the open
   descriptor would close it if TOCTOU hardening is wanted.

2. **`notAFile` names FIFO and socket only** (`Pipeline.swift:727`). The stat test
   checks `S_IFIFO` and `S_IFSOCK` and nothing else, so a character device that never
   reaches end of file, such as a terminal, would pass the stat test, report size 0
   at `Pipeline.swift:730`, and could block in `handle.read` at `Pipeline.swift:737`.
   On `e6b98f94` this is hard to reach through `Pipeline.read`: since CHE-253 a link
   is typed by its target (`Pipeline.swift:645-646` at `e6b98f94`), so
   `console.txt -> /dev/tty` or `dump.txt -> /dev/zero` has no text extension and goes
   to the image decoder instead of `readTextFile`. Measured: both print
   `cannot read <name>` and exit 1 within a second (run with no controlling
   terminal, so the interactive terminal case is read, not measured). A direct caller
   of `readTextFile` with such a path still has only the FIFO/socket guard.

3. **Under `--no-text-files` a FIFO gets the image decoder's message, not
   `notAFile`** (`Pipeline.swift:679`). When `textFiles` is false, `Pipeline.read`
   sets `kind = nil` for a text name, so the name goes straight to the image decoder
   (`Pipeline.swift:696-702`) and the FIFO/socket check at `Pipeline.swift:727` never
   runs. The source comment at `Pipeline.swift:722-724` says the image decoder opens a
   FIFO and hangs; the review's own run of `cheapshot --no-text-files pipe.txt` on a
   FIFO printed `cannot read pipe.txt` and exited 1 at once. The two disagree, so treat
   "does not hang" as one measurement on one host, not a guarantee. Every cheapshot-mcp call that can name a text
   file passes `--no-text-files` (`mcp/src/args.ts:105`), so its callers see the generic refusal. The CHANGELOG line that
   a FIFO "is refused with `not a regular file` before it is opened"
   (`CHANGELOG.md:41`) describes the default text lane only.

## Test gaps

1. **No socket test.** `S_IFSOCK` is handled at `Pipeline.swift:727`, but the only
   non-regular-file test uses a FIFO (`PipelineTests.swift:546`). A Unix socket under
   a text name is untested.

2. **No directory-under-a-text-name test.** Nothing exercises a read that throws at
   `Pipeline.swift:737`; the new tests use regular files, sparse files, a one-hop
   symlink, `/dev/zero` and a FIFO (`PipelineTests.swift:503`, `:517`, `:527`, `:535`,
   `:546`). The `else { throw ReadError.unreadableText }` on that line works (measured
   with a directory named `notes.txt`), but no test pins it.

3. **No growing-regular-file test.** The bounded read is exercised only through
   `/dev/zero` (`PipelineTests.swift:535`), a device whose reported size is 0. No test
   proves the stat-then-grow path where `Pipeline.swift:730` passes and
   `Pipeline.swift:737-738` must catch the extra byte.

4. **The bounded-read test calls `readTextFile` directly.** `PipelineTests.swift:535`
   reaches the read through `readTextFile`, not `Pipeline.read`. On `e6b98f94` a
   text-named link to `/dev/zero` goes to the image decoder through `Pipeline.read`
   (risk 2), so the CLI path for that input is not the one the test covers.

5. **No `--no-text-files` FIFO test.** The CLI test covers only the over-cap file
   (`Tests/CheapshotCLITests/RunnerTests.swift:131-143`). Nothing pins that a FIFO
   named `*.txt` under `--no-text-files` fails fast through the image decoder
   (`Pipeline.swift:679`, `Pipeline.swift:696-702`) rather than waiting for a writer.

6. **No `--text` escape-hatch test.** `RunnerTests.swift:142` only checks that stderr
   mentions `--text`. Nothing proves that `cheapshot --text` actually reads a file
   over the cap, which is the remedy the docs and the message promise
   (`Runner.swift:574`, `use.md:59-60`).

7. **No CLI test for the `notAFile` message or exit code.** The generic catch at
   `Runner.swift:633-637` and the exit at `Runner.swift:696` are untested for a FIFO,
   so the `not a regular file (a FIFO or socket)` string (`Pipeline.swift:302`) is not
   pinned at the CLI level.

8. **No multi-hop symlink size test.** The only size-through-a-link test is one hop
   to a regular file (`PipelineTests.swift:517`). CHE-253 tests a chain for the type,
   not for the size, so a later edit to the resolve at `Pipeline.swift:720` could
   stop a two-hop link from being sized by its target with no test failing.

## Follow-ups

1. Extend the `notAFile` guard at `Pipeline.swift:727` to reject every non-regular
   file, or at least `S_IFCHR` and `S_IFBLK`, so a direct `readTextFile` caller cannot
   block on a terminal; or document that the guard is FIFO and socket only. Either
   extension has knock-on edits: `/dev/zero` is `S_IFCHR`, so rejecting it breaks
   `testAnEndlessSourceStopsAtTheCap` (`PipelineTests.swift:535`), which would then
   need a growing regular file to exercise the bounded read (test gap 3); and
   rejecting every non-regular file also catches `S_IFDIR`, so a directory named
   `notes.txt` would print `not a regular file (a FIFO or socket)` instead of
   `cannot read text` unless directories are left out or the message at
   `Pipeline.swift:302` is updated.
2. Narrow the CHANGELOG line at `CHANGELOG.md:41` to the default lane, or say that
   under `--no-text-files` (and so in cheapshot-mcp) a FIFO is refused as
   `cannot read`.
3. Document the `not a regular file (a FIFO or socket)` refusal and its exit 1 in
   `site/src/content/docs/use.md:59-60`; today only the 50 MB refusal is documented,
   while the code adds a second refusal (`Pipeline.swift:302`).
4. Add a test for a socket, a test for a directory named `*.txt`, and a test for a
   regular file that grows past the cap after the stat, so the branches at
   `Pipeline.swift:727`, `Pipeline.swift:737` and `Pipeline.swift:738` are each
   pinned.
5. Confirm that `FileHandle.read(upToCount:)` fills the request for a regular file
   under the cap; if it can return short, loop until `textFileLimit + 1` or end of
   file, so a large file under the cap is not silently truncated
   (`Pipeline.swift:737`).
6. Note that `--text` still reads the whole file into memory with no cap
   (`Runner.swift:574`); the docs send over-cap files there (`use.md:59-60`), so a
   multi-gigabyte log is bounded in the file lane but not in `--text`. The CHANGELOG
   says so (`CHANGELOG.md:41`, "`--text` is unchanged and has no cap"); `use.md` does
   not.
7. Add a CLI test that runs `cheapshot --text` on a file over the cap and gets the
   text, and a CLI test for the FIFO refusal message and exit 1.

## Verdict

sound with follow-ups

The change meets its stated goal: the 50 MB boundary is exact (at-cap read, one byte
over refused), the size is taken from the link target and the read is bounded so a
growing file or a size-0 device cannot blow memory, a read that fails still throws
`unreadableText`, the FIFO/socket refusal removes the default-lane hang, and the
refusal message and exit 1 match `use.md:59-60` and the CLI. The follow-ups are
narrow: a guard that names only FIFO and socket (risk 2), a differently worded FIFO
refusal under `--no-text-files` (risk 3), the undocumented `notAFile` message, and
missing tests. None of them redacts less than main; they affect edge inputs, not the
normal text lane.
