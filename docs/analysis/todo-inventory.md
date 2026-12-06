# TODO, FIXME and placeholder inventory (CHE-572)

Read-only inventory, checked against the current tree origin/main `6f0ac742`. No source file is changed by this card.
The scope is `Sources/`, `plugin/`, `mcp/src/`, `scripts/` and `ci/`.

## Summary

No TODO, FIXME, XXX or HACK marker exists in any of the five directories, and no
"not implemented" text exists either. A wider search for `not yet`, `not built yet`,
`not available yet`, `unimplemented`, `TBD` and `WIP` finds one deliberate stub and no marker:
`redact --preset` is refused with "is not available yet" (`Sources/CheapshotCLI/Options.swift:469-470`
and `:513`), a usage error pinned at `Tests/CheapshotCLITests/OptionsTests.swift:450-452`. The tree
is marker-clean.

Two loose searches return hits that are not markers:

- `XXX` matches the `XXXXXX` suffix in `mktemp` templates (`mktemp ...XXXXXX`), which is the
  portable way to ask for a random suffix, not a marker.
- `XXX` matches `\uXXXX` in one prose comment about JSON escaping
  (`mcp/src/server.ts:146`), where `XXXX` means "four hex digits".

Because there are no markers, there is no marker without a covering CHE ticket: the
acceptance question ("whether a CHE ticket covers it") is vacuously true for every row, and
there are no rows. The Follow-ups section records the one action that keeps this true.

The search covered every file under the five directories, including Swift sources, shell
scripts and hooks, the TypeScript MCP server, the CI helper sources and the test-floor
manifests under `scripts/test-floors/`.

## Markers

**No markers found.** There is no row to list. The commands used were:

```
grep -rnE '(^|[^A-Za-z0-9])(TODO|FIXME|XXX|HACK)([^A-Za-z0-9]|$)' Sources plugin mcp/src scripts ci
grep -rniE 'not implemented' Sources plugin mcp/src scripts ci
grep -rniE 'not (built |available )?yet|unimplemented|(^|[^A-Za-z])(TBD|WIP)([^A-Za-z]|$)' Sources plugin mcp/src scripts ci
```

The first pattern requires a non-alphanumeric character (or start of line) on each side of
the marker, so it does not match `XXXXXX` or `\uXXXX`; a plain `grep -rn XXX` would. The
second is case-insensitive and has no word-boundary constraint, because the placeholder
phrase is prose and can appear mid-sentence. The third returns four lines: the `redact --preset`
stub above (`Options.swift:469` and `:513`) and two comments that use "not yet" in its plain sense
(`Sources/CheapshotCore/Pipeline/Pipeline.swift:519`,
`Sources/CheapshotPortable/Redaction/CookieChain.swift:1238`).

For transparency, the hits a looser search returns, none of which is a marker:

| File:line | Text | Kind | Covered by a CHE ticket |
|---|---|---|---|
| `plugin/hooks/cheapshot-read.sh:619` and 3 more `mktemp` calls in that file | `cheapshot-err.XXXXXX` and similar | `mktemp` random suffix | n/a, not a marker |
| `plugin/tests/test-hook.sh` (29 lines), `plugin/tests/test-warm.sh:16` | `case.XXXXXX`, `err.XXXXXX` and similar | `mktemp` random suffix | n/a, not a marker |
| `scripts/check-golden-numbers.sh:26`, `scripts/check-workflows.sh:328`, `scripts/docling-save:65`, `scripts/test-check-golden-numbers.sh:9`, `scripts/test-check-test-floors.sh:9`, `scripts/test-check-windows-pins.sh:6` | `...XXXXXX` | `mktemp` random suffix | n/a, not a marker |
| `mcp/src/server.ts:146` | `escaped as \uXXXX too` | prose about JSON hex escapes | n/a, not a marker |

`Sources/` and `ci/` have no hits under the two marker patterns above, loose or strict.

A case-insensitive loose search (`grep -rniE 'todo|fixme|hack|xxx'`) adds more non-markers: the
Mongolian "Todo" script name at `Sources/CheapshotPortable/Redact/OutputNaming.swift:207`,
lowercase `xxxx` mask examples in `Sources/CheapshotPortable/Redaction/Validators.swift:236`,
`:249` and `:319`, and `xxxxxxxx` filler bytes in fake image headers in
`plugin/tests/test-hook.sh` (for example line 530). None of these is a marker either.

## Follow-ups

1. **Keep the tree marker-clean, and give any new marker a CHE id.** If a TODO, FIXME, XXX
   or HACK is added later, put the ticket id in the same comment (for example
   `// FIXME(CHE-123): ...`) so the next inventory can answer the coverage column without
   reading `git log`. This is a convention, not a code change; no ticket is needed now.
2. **Consider a CI check, only if markers start appearing.** A `scripts/check-*.sh` gate that
   runs the strict grep above and fails on any hit would keep this inventory from drifting.
   It is not warranted while the count is zero, and adding it is out of scope for this card.
3. **Leave the `\uXXXX` comment alone.** It is correct prose, and changing it to avoid the
   substring would make the comment less clear. Any future strict grep must keep the
   word-boundary form so this comment does not trip it.
