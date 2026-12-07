# Docs check: Makefile targets against README and CI

Read-only audit of the Makefile's targets against README.md and the GitHub
workflows (`.github/workflows/ci.yml`, `.github/workflows/release.yml`). No
source file was changed. Built at 6f0ac742; every line number is checked against
the current tree origin/main e5a2ec19 (README.md moved in #230, so its two make
lines are now 37 and 38).

## Summary

The Makefile defines six targets: `all`, `build`, `check`, `test`, `install`
and `clean` (Makefile:12, 18, 33, 42, 45, 49). README.md names only two
invocations, `make` (README.md:37) and `sudo make install` (README.md:38). The
workflows call `make build check` (ci.yml:70, release.yml:41) and `make build`
(ci.yml:156); no workflow calls `all`, `test`, `install` or `clean` by name.

Three targets are never named in README.md or a workflow: `all`, `test` and
`clean`. `all` is still reached implicitly, as the default goal of a bare
`make` (README.md:37); `check` is named by the explicit `make build check`
calls (ci.yml:70, release.yml:41) and also reached through `all` and `install`. Outside the spec's scope, the docs site's install page
does name `make test` ("runs the suite", site/src/content/docs/install.md:59).
`test` is the one with a behavioral gap: it runs the full `swift test` (Makefile:43), while CI
deliberately splits the slow suites out of its main test job (ci.yml:63 skips
`OCRBandingTests`, `MaskDifferentialTests` and `RedactLargePageTests`; ci.yml:104,
116, 130 run them in separate jobs). Nothing in README.md, CI or the site page
tells a contributor that `make test` is the slow, whole-suite path.

## Targets

| Target | What it runs | Mentioned by README.md or a workflow |
|---|---|---|
| `all` (default) | Depends on `build check`, so `make` builds the universal binary and then gates it (Makefile:12). | README.md:37 runs `make`, which is this target. No workflow calls `all`; ci.yml:70 and release.yml:41 call `make build check` explicitly, which is the same pair. |
| `build` | Stamps `Sources/CheapshotCore/BuildInfo.swift`, runs `swift build -c release --arch arm64 --arch x86_64`, restores the stamp file, copies the product to `./cheapshot` and prints `--version` (Makefile:18-31). | README.md:37 (`make` reaches it through `all`); README.md:38 (`install` depends on it). ci.yml:70, ci.yml:156, release.yml:41. |
| `check` | Requires `./cheapshot` to exist, be universal (`lipo`), carry minos 13.0 on both slices (`otool`) and be stamped (Makefile:33-40). | README.md:37 (`make` reaches it through `all`). ci.yml:70, release.yml:41. |
| `test` | Runs `swift test` with no filter, so every suite including the slow arms (Makefile:42-43). | Not mentioned by README.md (the docs site names it: site/src/content/docs/install.md:59). Not called by any workflow; CI runs `swift test` directly with a skip list (ci.yml:63) and the slow suites in separate jobs (ci.yml:104, 116, 130). |
| `install` | Depends on `build check`, then `install -d $(PREFIX)/bin` and `install -m 755 ./cheapshot $(PREFIX)/bin/cheapshot`; `PREFIX` defaults to `/usr/local` (Makefile:2, 45-47). | README.md:38 (`sudo make install`, with `PREFIX=...` to change). No workflow calls it. |
| `clean` | `rm -rf .build ./cheapshot` (Makefile:49-50). | Not mentioned by README.md. No workflow calls it. |

## Mismatches

1. `make test` is undocumented in README.md and slower than CI. README.md never
   names `make test`; CI never calls it; the docs site says only that it "runs
   the suite" (site/src/content/docs/install.md:59). The recipe runs the
   unfiltered `swift test` (Makefile:43), while ci.yml:63 runs the same suite
   minus `OCRBandingTests`, `MaskDifferentialTests` and `RedactLargePageTests`,
   and those three run as separate jobs (ci.yml:104, 116, 130). A contributor who
   runs `make test` gets the banding arms (about 20 minutes) and mask arms (about
   12) that CI isolates (ci.yml:76), with no note that this is expected.

2. `make` is documented by its outcome, not its gate (minor). README.md:37 says
   `make` gives a "universal binary at ./cheapshot, macOS 13 or newer", which are
   two of the three things `check` asserts (Makefile:33-40); it does not say the
   run fails when they do not hold, and it never mentions the build stamp check
   (Makefile:39). The docs site does name the gate ("checks it is universal with
   a macOS 13 floor", site/src/content/docs/install.md:52).

3. `make install` is documented as a copy, but it rebuilds and gates first.
   README.md:38 says `sudo make install` "copies it to /usr/local/bin"; the
   target depends on `build check` (Makefile:45), so it re-stamps, rebuilds and
   runs the universal/minos/stamp gate before installing. The copy is the last
   step, not the only one.

4. `make clean` is undocumented. It removes `.build` and `./cheapshot`
   (Makefile:50), but neither README.md nor any workflow names it, so a stale
   build tree has no documented reset path.

Checked and not mismatches:

- ci.yml:156 (`test-mask-e2e`) calls `make build` without `check`. That job
  builds once for the end-to-end mask run, and ci.yml:70 and release.yml:41 run
  the full `make build check`, so the gate still runs in CI. README.md documents
  only the local path, which is fine.
- `PREFIX`: README.md:38 names the `/usr/local/bin` default and `PREFIX=...` to
  change it, and Makefile:2 defaults `PREFIX` to `/usr/local`. They agree.

## Follow-ups

1. Add one README line for `make test` (and optionally `make clean`), noting
   that it runs the whole suite including the slow arms CI splits out.
2. Optionally note in README.md:37 that `make` fails when the binary is not
   universal, not minos 13.0 or not stamped, so a plain `swift build` is not
   enough for `check` to pass.
3. Optionally note in README.md:38 that `make install` rebuilds and gates before
   copying.
4. Consider a `make test-fast` target that mirrors ci.yml:63's skip list, so a
   local run can match CI's main test job without waiting on the slow arms.
   Advisory only; it would not change what `make test` does.
