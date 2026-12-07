# Review: scripts/check-*.sh for fragile shell patterns (advisory)

Read-only review of the 17 `scripts/check-*.sh` files. Written against a63fa96d; current tree origin/main e5a2ec19 (no `scripts/check-*.sh` line moved between the two, so every line cited holds at both). No source file was changed. Every claim cites a file:line that exists in the repo. Findings are advisory: none of them is a live bug today, because the current argument values are constant paths with no spaces and the current callers are single runs. They are the places where a later edit or a different caller can break the check silently.

## Summary

The check scripts are, on the whole, careful. Most open with `set -e`, quote the paths they interpolate, and use `|| { echo ...; exit 1; }` for the steps that must gate. The fragile patterns cluster in four places:

1. `scripts/check-workflows.sh` expands several path variables unquoted (`$r`, `$p`, `$n`, `$i`) and splices `$f` into a Ruby source string.
2. `scripts/check-site.sh` and `scripts/check-mask.sh` run `cd` inside command substitutions with no error check, and `check-site.sh` builds `for` lists from unquoted command substitution. Each still fails closed later in the script, so the cost is a misleading message, not a false pass.
3. `scripts/check-mask.sh`, `scripts/check-redact-portable-tests.sh` and `scripts/check-redaction-tests.sh` do not set `-e` (the last two set nothing at all). This is deliberate for their fail counters and status capture, and the review found each gate still fails closed when a helper fails, so this is a style note rather than a masked-failure defect.
4. `scripts/check-golden-numbers.sh` sorts with the locale default and no `LC_ALL=C`.

None of these changes what is redacted or masked, so the redaction rule does not apply to this review.

## Findings

### Unquoted variable expansions

- `scripts/check-workflows.sh:13`, `:14`, `:17`, `:18`, `:19`, `:20`, `:21`, `:22`, `:23`, `:24`, `:25`, `:26`, `:27`, `:28` pass `$r` unquoted to `grep`. `$r` is set at `scripts/check-workflows.sh:12` to `.github/workflows/release.yml`, which has no spaces, so it works today. A path with a space or a glob character would split the argument and the grep would test the wrong file.
- `scripts/check-workflows.sh:30` uses `test -f $p` and `scripts/check-workflows.sh:31` to `:35` use `$p` unquoted. `$p` is set at `scripts/check-workflows.sh:29` to `.github/workflows/pages.yml`.
- `scripts/check-workflows.sh:43` uses `test -f $n` and `scripts/check-workflows.sh:44` to `:48` use `$n` unquoted. `$n` is set at `scripts/check-workflows.sh:42` to `.github/workflows/npm-publish.yml`.
- `scripts/check-workflows.sh:356` uses `test -f $i`, and `scripts/check-workflows.sh:405` passes `$i` unquoted to `ruby` as an argument. `$i` is set at `scripts/check-workflows.sh:355` to `.github/workflows/ios-core.yml`.
- `scripts/check-workflows.sh:334`, `:335` and `:340` run `sh $p` unquoted under the stub PATH, where `$p` is `scripts/check-redact-portable-tests.sh` (`scripts/check-workflows.sh:333`). Same split risk, lower impact because the value is a repo-relative constant.
- `scripts/check-site.sh:57`, `:59` and `:60` expand `$live` and `$base` unquoted inside `$(echo ...)`. This is intentional and load-bearing, not a defect: the values do contain spaces today (`docs/site-colors.txt:12` records `oklch(14.5% 0 0)` and similar), and `$live` starts with a leading space (`scripts/check-site.sh:46` and `:53`), so the unquoted `echo` normalises both sides to single spaces before the compare. Quoting them would make the compare fail on every run. The only residual risk is a glob character in a value, which `oklch(...)` text does not hold. A comment saying so would stop a later "fix".
- `scripts/check-site.sh:13` and `scripts/check-site.sh:64` build `for` lists from unquoted command substitution (`$(cd src/content/docs && find ...)` and `$(sed ...)`). Filenames or pairs containing a space would split into separate loop items.
- `scripts/check-ios-core.sh:150` iterates `for n in $skip_names` unquoted. This is intentional word splitting: `skip_names` is built only from suite names validated by `valid_suite` (`scripts/check-ios-core.sh:32`) to be alphanumeric plus underscore. It is safe, and noted so a reader does not "fix" it into a single quoted string that would break the loop.
- `scripts/check-ios-core.sh:120` passes `$filter` unquoted to `xcodebuild`. This is documented at `scripts/check-ios-core.sh:114` and carries `shellcheck disable=SC2086` at `scripts/check-ios-core.sh:119`; the filter holds zero or more `-skip-testing`/`-only-testing` words checked to have no spaces or glob characters. Safe and intentional.
- `scripts/check-mask.sh:128` runs `set -- $(printf '%s' "$box" | tr ',' ' ')`. This is intentional word splitting of a comma-separated `x,y,w,h` box into positional parameters. Safe, and noted for the same reason.

### Missing `set -e`

- `scripts/check-mask.sh:15` sets only `set -u`; there is no `set -e` and no `set -o pipefail`. The script is built around a `fails` counter (`scripts/check-mask.sh:24` to `:26`), so it deliberately does not abort early. But several commands run unchecked between the assertions: the exit capture at `scripts/check-mask.sh:83`, the warm-up loop at `scripts/check-mask.sh:108`, and the `exiftool` tagging at `scripts/check-mask.sh:156`. The review checked each one: the exit at `:83` is captured on purpose and tested at `:84`; the warm-up failures are non-fatal by design (comment at `scripts/check-mask.sh:105` to `:106`); an `exiftool` tagging failure at `:156` is caught by the tag count at `:160`. The script ends with `[ "$fails" = 0 ]` (`scripts/check-mask.sh:170`), so it fails closed. The worst case is a misleading `FAIL` line rather than a hard stop at the first broken step. Low.
- `scripts/check-redact-portable-tests.sh` sets no shell option at all. The file begins at `scripts/check-redact-portable-tests.sh:1`, and the first command is the argument-normalising `case` at `scripts/check-redact-portable-tests.sh:21`. It relies on explicit `|| exit 1` (for example `scripts/check-redact-portable-tests.sh:22`) and on capturing `status=$?` after `swift test` (`scripts/check-redact-portable-tests.sh:54` to `:55`). The count at `scripts/check-redact-portable-tests.sh:61` and the `floors_short` call at `scripts/check-redact-portable-tests.sh:66` run without `set -e`, but a failure there does not read as a pass: an empty `executed` fails at `scripts/check-redact-portable-tests.sh:74`, `floors_short` always ends with its `short:` line (`scripts/lib-test-floors.sh:76`), and an unreadable suite count makes the `[ "$ran" -ge "$floor" ]` test fail, which adds the suite to `short` (`scripts/lib-test-floors.sh:72`). `scripts/test-check-test-floors.sh` and `scripts/check-workflows.sh:333` to `:349` exercise the script against a stub `swift`. Style only.
- `scripts/check-redaction-tests.sh` also sets no shell option (file begins at `scripts/check-redaction-tests.sh:1`). It captures `status=$?` after `swift test` at `scripts/check-redaction-tests.sh:20` to `:21` and computes `executed` through `sort -n` at `scripts/check-redaction-tests.sh:26`. The same reasoning applies: an empty count fails at `scripts/check-redaction-tests.sh:37`, and the floors fail closed as above. Style only.

### Unchecked `cd`

- `scripts/check-mask.sh:16` computes `here=$(cd "$(dirname "$0")" && pwd)`. `scripts/check-mask.sh:17` computes `bin=$(cd "$(dirname "${1:-./cheapshot}")" && pwd)/$(basename ...)`. Both are command substitutions with no `set -e`. If the `cd` fails, the `&& pwd` short-circuits, the substitution is empty, and `bin` becomes `/cheapshot`. The later guard at `scripts/check-mask.sh:19` then exits 2 with "no binary at /cheapshot"; `cd` does print its own error on stderr first, so the cause is visible. Fails closed; low.
- `scripts/check-site.sh:13` runs `$(cd src/content/docs && find ...)` inside a `for` list. `scripts/check-site.sh:2` sets `-e`, but `-e` does not abort a command substitution, and the `&&` means a failed `cd` yields an empty list rather than an error. The loop at `scripts/check-site.sh:14` to `:16` then runs zero times and that check passes with nothing checked. The script as a whole still fails, because `scripts/check-site.sh:31` and `:32` read files under the same `src/content/docs` folder. Low.
- `scripts/check-site.sh:5` runs a bare `cd site`. It is checked implicitly by `set -e` at `scripts/check-site.sh:2`, so it is not a live defect, but it is a `cd` with no explicit `|| exit 1` guard and is listed for completeness.
- The remaining `cd` lines rely on `set -e` and are therefore checked, though implicitly: `scripts/check-docling-save.sh:6`, `scripts/check-golden-numbers.sh:17`, `scripts/check-ios-core.sh:49`, `scripts/check-mcp.sh:4`, `scripts/check-no-canimport-appkit.sh:9`, `scripts/check-phase2.sh:3`, `scripts/check-phase3.sh:5`, `scripts/check-plugin.sh:4`, `scripts/check-windows-pins.sh:7`, `scripts/check-workflows.sh:4`. No change needed; noted so the pattern is complete.
- `scripts/check-formula.sh`, `scripts/check-license.sh` and `scripts/check-readme.sh` have no `cd` at all: they read repo-relative paths (`scripts/check-formula.sh:3` and `:14`, `scripts/check-license.sh:4` to `:5`, `scripts/check-readme.sh:3`) from the caller's working directory, unlike the scripts above that `cd "$(dirname "$0")/.."` first. Run from another folder they fail closed with a misleading message (for example "formula missing"). Every current caller runs them from the repo root. Low.

### Locale-dependent sort

- `scripts/check-golden-numbers.sh:44` pipes into `sort -u`, and `scripts/check-golden-numbers.sh:46` and `scripts/check-golden-numbers.sh:49` pipe into `sort | uniq -d`. No `LC_ALL` is set anywhere in the script. Sort order therefore depends on the caller's locale. Only `:44` sorts names; `:46` and `:49` sort digit strings, where every locale gives the same order. In a locale whose collation treats two distinct names as equal, `sort -u` at `:44` could drop one of them, which is the one real (remote) hazard. The duplicate grouping otherwise works because identical strings collate together and the consumers at `scripts/check-golden-numbers.sh:51` to `:63` use `grep -c` and `grep -x`, which are order-independent, so the live impact is low. The fragile part is any future positional use of `$tmp/merged` or `$tmp/dups`, which would become locale-unstable. `LC_ALL=C sort` would remove the dependency.
- `scripts/check-redact-portable-tests.sh:61` and `scripts/check-redaction-tests.sh:26` use `sort -n`. Numeric sort on digit strings is locale-independent, so these are safe and are listed only to distinguish them from the plain sort above.

### Fragile `&&` / `||` idioms

- `scripts/check-docling-save.sh:29` reads `A && { ...; exit 1; } || [ $? -eq 2 ] || { ...; exit 1; }`. It relies on `$?` surviving the `&&` short-circuit to carry the tested command's exit code. It is correct, and because the first brace block always ends in `exit 1`, nothing added to that block can change the `$?` that `[ $? -eq 2 ]` sees; it breaks only if that `exit 1` is removed. An `if`/`case` on a captured status would read more plainly. Nit.
- `scripts/check-docling-save.sh:30` and `scripts/check-docling-save.sh:51` to `:52` use `cmd && { ...; exit 1; } || true` to assert that a command fails. A failing `echo` inside the brace block cannot be swallowed: `exit 1` still runs. The real weakness is that `|| true` accepts any nonzero exit, including 126, 127 or a crash, as the expected refusal, where `:29` pins the documented code 2. A broken `scripts/docling-save` that fails for the wrong reason would pass these two assertions. Low.

### Predictable temp paths

- `scripts/check-phase2.sh:9` and `scripts/check-phase2.sh:10`, and `scripts/check-phase3.sh:12` and `scripts/check-phase3.sh:13`, write and read the fixed path `/tmp/cheapshot-swift-test.log`. Two concurrent runs overwrite each other's log, so the "Executed" line printed could describe the other run. Impact is small: no workflow runs either script (the comment at `scripts/check-plugin.sh:35` to `:36` says so for phase 3, and neither appears under `.github/workflows/`). The other scripts use `mktemp` (`scripts/check-docling-save.sh:11`, `scripts/check-golden-numbers.sh:26`, `scripts/check-formula.sh:33`, `scripts/check-workflows.sh:328`) or a PID-suffixed name under `$TMPDIR` (`scripts/check-redaction-tests.sh:18`, `scripts/check-redact-portable-tests.sh:53`), so this is an outlier. Not one of the four named patterns, but it is a fragile shell pattern worth recording.

### Shell variable spliced into Ruby source

- `scripts/check-workflows.sh:8` builds Ruby code as `"begin; YAML.load_file('$f', ...)"`, splicing `$f` into a single-quoted Ruby string. `$f` comes from the glob at `scripts/check-workflows.sh:5` and is a workflow filename with no quote character, so it works. A filename containing a single quote would produce invalid Ruby and fail the parse check with a confusing message. Passing `$f` as a separate `ARGV` argument, as the same script already does for `ios-core.yml` (`scripts/check-workflows.sh:358` reads `ARGV[0]`, passed at `:405`) and `scripts/check-windows-pins.sh:13` and `:24` do, would avoid it.

## Scripts with no findings

The following scripts quote every interpolated path, set `-e`, guard any `cd` they run through `set -e`, and use no locale-sensitive sort or fragile `&&`/`||` assertion (`check-formula.sh`, `check-license.sh` and `check-readme.sh` run no `cd`; see the note under Unchecked `cd`):

- `scripts/check-formula.sh` (`set -e` at `scripts/check-formula.sh:2`; the tap render is quoted at `scripts/check-formula.sh:14`).
- `scripts/check-license.sh` (`set -e` at `scripts/check-license.sh:3`; the `git ls-files` pipeline at `scripts/check-license.sh:5` is quoted and ends in `|| true` on purpose).
- `scripts/check-mcp.sh` (`set -e` at `scripts/check-mcp.sh:3`; the `cd` at `scripts/check-mcp.sh:4` is quoted and covered by `-e`).
- `scripts/check-no-canimport-appkit.sh` (`set -e` at `scripts/check-no-canimport-appkit.sh:8`; it captures grep's exit deliberately at `scripts/check-no-canimport-appkit.sh:11` and fails closed at `scripts/check-no-canimport-appkit.sh:12` to `:16`).
- `scripts/check-plugin.sh` (`set -e` at `scripts/check-plugin.sh:3`; the `cd` at `scripts/check-plugin.sh:4` is quoted and covered by `-e`; the `grep` at `scripts/check-plugin.sh:50` sits in an `if` so `-e` does not misfire).
- `scripts/check-readme.sh` (`set -e` at `scripts/check-readme.sh:2`; the `wc` count at `scripts/check-readme.sh:3` is quoted and compared quoted at `scripts/check-readme.sh:4`).
- `scripts/check-windows-pins.sh` (`set -e` at `scripts/check-windows-pins.sh:6`; the workflow path at `scripts/check-windows-pins.sh:8` is quoted and passed quoted to Ruby at `scripts/check-windows-pins.sh:24`).

`scripts/check-ios-core.sh` is close to clean: its only unquoted expansions are the two documented, intentional word-splits at `scripts/check-ios-core.sh:120` and `scripts/check-ios-core.sh:150`, so it is listed under Findings rather than here only to keep those two visible.

## Follow-ups

Advisory only. Nothing here was applied, because this task changes no source file.

1. Quote `$r`, `$p`, `$n` and `$i` in `scripts/check-workflows.sh`, and pass `$f` to the Ruby parser as an argument instead of splicing it at `scripts/check-workflows.sh:8`. This is the largest single set of unquoted expansions and the cheapest to harden.
2. Set `LC_ALL=C` before the sorts at `scripts/check-golden-numbers.sh:44`, `:46` and `:49`, so the merged-list order cannot change with the caller's locale.
3. Optional: add `|| exit 1` guards to the `cd` substitutions at `scripts/check-mask.sh:16`, `scripts/check-mask.sh:17` and `scripts/check-site.sh:13`, so a bad working directory fails at that line with a clear message. Both scripts already fail closed later, so this is about the message, not correctness.
4. Replace `|| true` at `scripts/check-docling-save.sh:30` and `:52` with a check of the expected exit code, as `:29` does, so a crash cannot pass for a refusal.
5. Add a one-line comment at `scripts/check-site.sh:57` that the unquoted `echo` is the whitespace normaliser, so nobody quotes it.
6. Optional, style only (the gates already fail closed): consider `set -e` for `scripts/check-redact-portable-tests.sh` and `scripts/check-redaction-tests.sh` around the parts that are not deliberately capturing a status, or add explicit `|| exit 1` to the `sed`/`sort`/`floors_short` lines at `scripts/check-redact-portable-tests.sh:61`, `scripts/check-redact-portable-tests.sh:66`, `scripts/check-redaction-tests.sh:26` and `scripts/check-redaction-tests.sh:30`. The `status=$?` capture after `swift test` must stay outside `-e`, or be wrapped in `set +e`/`set -e` as `scripts/check-ios-core.sh:118` to `:121` already do.
7. Replace the fixed `/tmp/cheapshot-swift-test.log` in `scripts/check-phase2.sh:9` and `scripts/check-phase3.sh:12` with a `mktemp` path, matching the rest of the set.
8. Leave the intentional word-splits at `scripts/check-ios-core.sh:120` and `scripts/check-ios-core.sh:150` and the `set --` at `scripts/check-mask.sh:128` as they are; they are correct. Only `:120` carries its reasoning in a comment (`scripts/check-ios-core.sh:113` to `:115`); a short comment at the other two would protect them the same way.
