# Advisory review of PR #196 (commit ef900160): Cookie redaction, more curl cookie forms caught (CHE-402)

Read-only review. Nothing here ships; it feeds the morning Claude review. The change was already
through pre-push, Fable and Neon rounds, so this looks for anything they left open, especially a
case that masks less than main or fails open. Line numbers are from the current tree `6f0ac742`:
`CookieChain.swift` and `CookieChainDifferentialTests.swift` are unchanged since `ef900160`, so
their numbers hold at the commit too; `CookieChainTests.swift` changed after it, so its numbers
are the current tree's. This review records no test run; it is a read of the code and tests.

## Summary

The commit widens two Cookie readings. Rule 14's curl `-b`/`--cookie` reading now accepts a name
that starts with `^`, `[`, `:` or a backtick, an escaped space in the bare word, a whole flag word
inside quotes, a quote opened inside the bare word, and `\` plus a line break after the flag
(`Sources/CheapshotPortable/Redaction/CookieChain.swift:987`, `:995`, `:1014`, `:1135`). Rule 7's
CHE-149 tail now accepts an empty name and NBSP or ideographic space by the second pair's `=`
(`:1427`). The quote tracker gained a carried-open-quote rule, a `\"` doubt and a PowerShell
backtick escape (`:919`, `:947`, `:961`).

The architecture is additive by design: the attached and unguarded cue lists are read separately
and unioned (`:457`), the JSON pass runs three times and unions (`:476`), and each rule's output is
unioned (`:430`). I checked every changed path against that claim. The wider bare-word region
(`:1135`) only extends where main stopped, the new `kept` drop span deliberately uses main's
narrower first-whitespace word so a quote in a bare word cannot swallow a later quoted flag
(`:1067`), and no changed branch removes a cue that main produced. I found no case where the change
masks less than main. The gaps below are forms the widening does not reach, not regressions.

## Correctness risks

1. A quoted long flag is not read. `curl "--cookie=sid=<v>"` is not read by rule 14, so `<v>` may stay visible unless another
   rule catches it. The new whole-word-quoted path gates on the unit after the dash being a curl
   short-flag unit (`Sources/CheapshotPortable/Redaction/CookieChain.swift:989`), and `--cookie`'s next unit is a
   second `-`, which `isCurlFlagUnit` rejects (`:824`, the `curlOtherFlags` set at `:822` has no
   `-`). The `--cookie` branch at `:1029` is then skipped because the code falls into the
   `else if !wordStart` arm at `:1025` for every quoted word. So the advertised "whole flag word
   quoted" form (`:985`) covers `-b` clusters only. This is not a regression, main did not read it
   either, but it is a hole in the change's own scope.

2. `--cookie=\` plus a line break is not joined. The continuation in `flagValue` is gated on
   `needSpace` (`:858`), and the `--cookie=` call passes `needSpace: false` (`:1031`), so
   `curl --cookie=\` newline `sid=<v>` reads the `\` as an ordinary name unit and the bare-word
   region ends at the line break (`:1142`). The spaced form `curl --cookie \` newline `sid=<v>`
   works because it goes through the `needSpace: true` path. Not a regression, but the new
   continuation covers `-b \`, `-b\` and `--cookie \` (`:858`, `:995`, `:1032`), not `--cookie=\`.

3. Rule 15's region for a bare word is narrower than rule 13's. `jsonPass` still ends a bare-word
   region at the first whitespace (`Sources/CheapshotPortable/Redaction/CookieChain.swift:530`),
   while `regionEnd` now skips an escaped space and tracks a quote opened in the word
   (`:1135` to `:1155`). So when a bare `-b` word continues past an escaped space into a
   JSON-looking pair, for example `curl -bsid=<v>\` space `t={"a":1}`, rule 13 may reach the pair
   through 13e without covering the JSON value, and rule 15 does not reach it (not run here). Additive only, so no regression,
   but the JSON value is left visible.

4. Fail-open on quote parity, already known and documented. The carried rule keys on the quote
   state at the line end (`:919`). A stray quote before `curl` on the same line flips parity, so
   `it's here: curl -d 'a` newline `b; c' -bsid=<v>` shows `<v>`. Main behaved the same, and the
   CHANGELOG records it, but it is a real fail-open the new tests do not pin.

5. Accepted over-mask, not a risk: a glued `|` stays inside the bare word (`:1139`), so
   `curl -bsid=<v>|jq .` masks `|jq`. This is widen-only, and the pipe stop is deferred to
   CHE-482. It is pinned at `Tests/CheapshotPortableTests/CookieChainDifferentialTests.swift:432`.

## Test gaps

1. No test for a quoted `--cookie` (`Sources/CheapshotPortable/Redaction/CookieChain.swift:987`,
   risk 1). The new tests at `Tests/CheapshotPortableTests/CookieChainTests.swift:820` and `:883`
   only exercise `-b` clusters inside quotes.

2. No test for `--cookie=\` plus a line break (risk 2). `Tests/CheapshotPortableTests/CookieChainTests.swift:820`
   covers `-b\`, `-b \` and `-b\` with quotes, but never the `--cookie=` form.

3. No test for a rule 15 JSON value after an escaped space in a bare `-b` word (risk 3). The JSON
   differential test checks `af48ce4` and `b86e4e0`
   (`Tests/CheapshotPortableTests/CookieChainDifferentialTests.swift:274`), but the fuzz inputs
   there are header and JSON shapes, not curl bare words with an escaped space.

4. The pipe-in-bare-word behavior is pinned by seven hand strings
   (`Tests/CheapshotPortableTests/CookieChainDifferentialTests.swift:432`) and is not part of the
   differential fuzz against `b86e4e0`. A future change to `regionEnd` could diverge on other pipe
   shapes without failing a test.

5. The same-line stray-quote fail-open (risk 4) is described in `CHANGELOG.md` but not pinned. The
   prose tests at `Tests/CheapshotPortableTests/CookieChainTests.swift:865` put the apostrophe on a
   different line from `curl` (`Here's the failing request:\ncurl ...`), so they do not exercise the
   parity flip.

6. The `kept` drop-span change (`Sources/CheapshotPortable/Redaction/CookieChain.swift:1067` to
   `:1081`) is pinned only by two hand strings at
   `Tests/CheapshotPortableTests/CookieChainTests.swift:898`. There is no fuzz over bare words that
   contain a quote and are followed by a later `--cookie`.

## Follow-ups

1. Let the quoted-word path accept a long flag: allow `--cookie` through the `isCurlFlagUnit`
   gate at `Sources/CheapshotPortable/Redaction/CookieChain.swift:988`, or route a quoted `--cookie`
   into the branch at `:1029`. Add the `curl "--cookie=sid=<v>"` test.

2. Join `--cookie=\` continuations: in `flagValue` (`:858`), also accept a `\` plus line break when
   `needSpace` is false and the unit at `j0` is that `\`. Add the `curl --cookie=\` newline test.

3. Make `regionCloses` for a bare word (`:530`) use the same escaped-space and quote-aware scan as
   `regionEnd` (`:1135`), so rule 15 reaches a JSON value the bare word continues into.

4. Fold pipe shapes into the differential fuzz against `b86e4e0`, so the deliberate `|` behavior is
   guarded beyond the seven hand strings at
   `Tests/CheapshotPortableTests/CookieChainDifferentialTests.swift:432`.

5. Pin the same-line stray-quote fail-open with a test, so a future quote-tracker change is a
   decision rather than a silent regression.

6. Consider widening `regionEnd`'s bare-word continuation to follow `\` plus a line break, the way
   `flagValue` now does (`:858`), so a bare word continued across a line is read whole. Low
   priority, the current stop at the line break matches main.

## Verdict

sound with follow-ups

No confirmed case where the change masks or redacts less than main. Every widened reading is
unioned into the existing output, the new `kept` span deliberately stays at main's narrow word so it
cannot drop a later cue, and the differential oracles now include rule 15 (`b86e4e0`). The open
items are forms the widening does not reach (a quoted `--cookie`, `--cookie=\` continuations, rule
15 after an escaped space in a bare word) plus test gaps around the pipe and stray-quote behavior.
None of them is a regression against main, so this does not need a fix; the follow-ups should land
as their own cards.
