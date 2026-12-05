# Advisory review: PR #4, scripts/docling-save and its check (CHE-380)

Reviewed commit: `c4d4dc0bc77fa2b23cb0e8e7ce1b0d46dc14dd52`, "scripts: docling-save, keep a PDF as Docling markdown and JSON plus cheapshot's page text (#4)", 2026-10-01.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the commit and the tree at origin/main `e6b98f94`. `git diff c4d4dc0 e6b98f94 -- scripts/docling-save scripts/check-docling-save.sh site/src/content/docs/docling.md` is empty, so the line numbers below hold at both commits. The builder could not run a shell; the morning review ran the `--name` and hash-fallback cases below against the script at `e6b98f94` with the check's fake docling, and says so where it quotes them.

## Summary

PR #4 adds a companion shell script, `scripts/docling-save` (122 lines), a check harness, `scripts/check-docling-save.sh` (56 lines), a CI step at `.github/workflows/ci.yml:240-241`, a docs page at `site/src/content/docs/docling.md`, a sidebar entry at `site/astro.config.mjs:41`, a README line at `README.md:62`, and credit lines at `docs/credits.md:13` and `site/src/content/docs/credits.md:16`. The script copies one PDF into a temp folder, calls Docling for markdown and JSON with pictures exported as files, calls cheapshot for redacted page text, rewrites Docling's absolute picture links to `images/`, and copies the finished folder into `<dest>/<slug>`.

The quoting is correct. Every path expansion is quoted (`scripts/docling-save:56,68-69,74,83,90,121`), the only unquoted expansion is the deliberate word split of `$OCR` (`scripts/docling-save:74`, with the `shellcheck disable=SC2086` at `:73`), and the check exercises a file name with spaces and an ampersand (`scripts/check-docling-save.sh:26,33`) through `cp`, `basename`, `mktemp` and the Python argv. The temp-folder trap is set after `T` is assigned and uses `:?` (`scripts/docling-save:65-66`), so a failure before that cannot delete anything. The missing-docling path fails closed with a clear message and exit 1 (`scripts/docling-save:57`).

The real risks are not in the quoting. They are that only one of the six outputs is redacted, that `--force` destroys the old package before the new copy succeeds, that `--name` is unvalidated, and that the check harness never exercises the three failure paths the script itself implements for Docling (`scripts/docling-save:57,75,77`).

## Correctness risks

1. **Only the cheapshot lane is redacted; the Docling markdown and JSON are raw.** `scripts/docling-save:82-84` is the only place cheapshot runs, so `report.ocr-pages.txt` is the only redacted file. The markdown is read from Docling and written back unchanged apart from the link rewrite and the header line (`scripts/docling-save:98-111`), and the JSON is copied byte for byte (`scripts/docling-save:78`). The docs page scopes "redacted" correctly, to that one file (`site/src/content/docs/docling.md:55`, and "it redacts emails, phone numbers and keys first" about cheapshot's text file at `site/src/content/docs/docling.md:64-65`), but it never says the markdown and JSON are not redacted, and a reader of a redaction tool's docs can easily assume the whole package is. An agent that reads `report.docling.md` for its headings and tables, which is the reason the page recommends Docling at all (`site/src/content/docs/docling.md:19-44`), sees the unredacted text. On a PDF with an email address or an API key in the body, the markdown and the JSON carry it into context. Severity: the sharpest risk here, and it is a design and wording risk rather than a defect in the shell.

2. **`--force` deletes the old package before the new one is copied.** `scripts/docling-save:120-121` runs `rm -rf "${OUT:?}"` and then `cp -R "$T/pkg" "$OUT"`. If the copy fails partway (disk full, permissions, a file name Docling wrote that the destination refuses), the old package is gone and the new one is partial. The header's claim that "Only the finished folder is copied into `<dest>`" (`scripts/docling-save:21-22`) is about the source being finished, not about the destination being atomic, and a synced folder sees the package absent for the length of the copy. Fix: copy into a sibling `"$DEST/.$NAME.tmp"` and `mv` it over the old folder, since a rename on the same filesystem is atomic, or rename the old folder aside and delete it only after the copy succeeds.

3. **The existence check races the Docling run.** `scripts/docling-save:63` checks `[ -e "$OUT" ]` before the temp folder is made and before the Docling run, which on a real PDF is minutes. The delete happens at `scripts/docling-save:120`. A folder created by another process, or by a second run of the script, during the conversion is removed without `--force`. Low severity, but the guard does not mean what its message says.

4. **`--name` is unvalidated.** `scripts/docling-save:46` accepts any string as the folder name and the only guard is non-empty (`scripts/docling-save:61`). Three consequences:
   - A name containing `/` (`--name sub/deck`) makes `OUT="$DEST/sub/deck"` (`scripts/docling-save:62`), but `mkdir -p` only creates `$DEST` (`scripts/docling-save:119`), and `cp "$SRC" "$T/in/$NAME.pdf"` (`scripts/docling-save:68`) points into a folder `mkdir -p "$T/in"` never created (`scripts/docling-save:67`). The run fails at that `cp` with a raw "No such file or directory" and exit 1, not the documented usage exit 2 (measured).
   - A name of `.` or `..` passes the non-empty guard and makes `$OUT` the dest folder itself or its parent. Without `--force` the existence check (`scripts/docling-save:63`) refuses with "`<dest>/.. exists`". With `--force` the whole conversion runs, then `rm -rf "${OUT:?}"` (`scripts/docling-save:120`) refuses the dot operand (POSIX `rm` will not remove `.` or `..`) and `set -e` exits 1, so nothing is deleted. Measured: `--name .. --dest top/dest --force` printed `rm: "." and ".." may not be removed`, exit 1, and `top/` kept its files. The harm is a wasted run and a confusing message, not data loss.
   - A name with spaces or upper case works, but it is not the slug the docs promise (`site/src/content/docs/docling.md:88-90`).
   The default slug path is safe: it lower-cases, collapses every run of non-alphanumerics to `-`, strips the ends and refuses an empty result (`scripts/docling-save:60-61`). Fix: run `--name` through the same filter, or document it as "must be a slug" and validate it.

5. **The `_artifacts/*` copy silently drops subfolders and fails on an empty folder.** `scripts/docling-save:79` uses `cp` without `-R` and hides every error with `2>/dev/null || true`. If Docling nests an artifact in a subfolder, the `cp` fails on it and the picture is missing, while the rewrite at `scripts/docling-save:101` still points the markdown at `images/<sub>/<file>`. If the folder is empty, the literal `*` fails too, and the run still exits 0 with `picture_files` 0 (`scripts/docling-save:113`). The check only exercises a flat folder (`scripts/check-docling-save.sh:20-21`), so neither case is caught. Fix: `cp -R` and fail loudly, or walk the folder in Python.

6. **The link rewrite assumes Docling writes absolute artifact paths and that the temp path holds no `)`.** `scripts/docling-save:100-101` counts and replaces `\]\([^)]*_artifacts/`. A `)` anywhere in `$T`, which comes from `mktemp -d "${TMPDIR:-/tmp}/docling-save.XXXXXX"` (`scripts/docling-save:65`), ends the match early and leaves the absolute path in the markdown. In the other direction, if a Docling version writes relative links already, `links` is 0 (`scripts/docling-save:100`) while the pictures exist, so the header line (`scripts/docling-save:108`) and the manifest (`scripts/docling-save:112`) undercount. The check's `grep -q "$T"` (`scripts/check-docling-save.sh:40`) catches the first case, but only because its own temp path has no parenthesis.

7. **The manifest's `ocr` field records the request, not what ran.** `scripts/docling-save:104` derives `with_ocr` from the `$OCR` string, and `scripts/docling-save:113` writes `"ocr": "rapidocr"`. If `onnxruntime` is missing and Docling skips OCR without a nonzero exit, the manifest and the header line (`scripts/docling-save:108`) still claim rapidocr ran. The docs page says OCR needs onnxruntime in the same environment (`site/src/content/docs/docling.md:80-84`), so this is the exact case it warns about.

8. **A missing cheapshot is silent, and a failing cheapshot looks the same as a missing one.** `scripts/docling-save:82-84` skips the page text with no line on stderr; the only trace is `"page_text": null` (`scripts/docling-save:114`) and the omitted sentence in the header (`scripts/docling-save:109`). When cheapshot is present but exits nonzero, its stderr is discarded (`scripts/docling-save:83`) and the partial file is removed, so Vision being unavailable, a corrupt page or a crash all end as `page_text: null`. Docling's failure paths keep the last log lines (`scripts/docling-save:75,77`); cheapshot's keeps nothing. Fix: keep a log the way Docling's path does, and print one stderr line when cheapshot is absent.

9. **`--help` exits 2.** `scripts/docling-save:50` calls `usage`, which exits 2 (`scripts/docling-save:26`). The docs page calls 2 a usage error (`site/src/content/docs/docling.md:100-103`) and the check pins it (`scripts/check-docling-save.sh:29`), so it is deliberate, but a caller who runs `docling-save --help` under `set -e` fails. Nit.

10. **`DOCLING` pointing at a directory passes the executable check.** `scripts/docling-save:57` uses `[ -x ]`, which is true for an executable directory, so a bad `DOCLING` surfaces as "docling failed" with the tail of its log (`scripts/docling-save:75`) rather than "docling not found". Nit.

11. **The manifest records one tool version where the docs promise versions.** The header says "tool versions" (`scripts/docling-save:13`) and the docs page repeats it (`site/src/content/docs/docling.md:56`), but `scripts/docling-save:112-114` records only `docling`. cheapshot has `--version` (`Sources/CheapshotCLI/Options.swift:178`), so recording it is a two-line change and makes a package reproducible later.

12. **The hash is taken after the copy, not from the saved bytes.** `scripts/docling-save:68-69` copies `$SRC`, then `scripts/docling-save:86-87` hashes `$SRC` again. If the source changes between the two, the manifest hash and the saved PDF disagree. Very low severity. Also, if both `shasum` and `sha256sum` are missing, the shell prints only its own "command not found" for `sha256sum` and `set -e` exits 127 (`scripts/docling-save:86`; the same shape measured with stand-in names), not the documented 1 with a `docling-save:` message.

## Test gaps

1. **Docling missing is untested.** `scripts/docling-save:57` prints "docling not found" and exits 1. Every run in the check passes an executable `DOCLING` (`scripts/check-docling-save.sh:29,33,51,53`), and the one failing case is a missing input (`scripts/check-docling-save.sh:30`), so this path never runs.

2. **A Docling failure is untested.** The fake docling always exits 0 (`scripts/check-docling-save.sh:15-24`), so the `tail -5` branch at `scripts/docling-save:74-75` has no test.

3. **Docling writing no markdown or JSON is untested.** The "docling wrote no markdown or JSON" branch at `scripts/docling-save:76-77` has no test; the fake always writes both.

4. **A present cheapshot is untested.** The check asserts only `page_text is None` (`scripts/check-docling-save.sh:47`), so the `cheapshot` call (`scripts/docling-save:83`), the non-null `page_text` (`scripts/docling-save:114`) and the extra sentence in the header (`scripts/docling-save:109`) never run.

5. **A failing cheapshot is untested.** The `|| rm -f` branch at `scripts/docling-save:83` has no test.

6. **`--no-ocr` is untested.** The flag (`scripts/docling-save:48`), the `ocr: null` manifest value (`scripts/docling-save:113`) and the "without OCR" header text (`scripts/docling-save:108`) have no test.

7. **`--name` is untested.** Only the default slug runs (`scripts/check-docling-save.sh:34-35`), so `scripts/docling-save:46` and `scripts/docling-save:62` are unexercised. A name with a space, a slash and `..` would each prove a risk above.

8. **The empty-slug refusal is untested.** `scripts/docling-save:61` has no fixture; a file named `&&&.pdf` reaches it.

9. **Three usage errors are untested.** An unknown option (`scripts/docling-save:51`), two positional arguments (`scripts/docling-save:52`) and a missing option value (`scripts/docling-save:46-47`) all exit 2 and none is exercised.

10. **The existing-folder case asserts only nonzero.** `scripts/check-docling-save.sh:51-52` uses `|| true`, so it does not pin exit 1 and never checks that the old folder was left intact. A sentinel file inside the old package would prove the refusal changed nothing.

11. **The `--force` case asserts only success.** `scripts/check-docling-save.sh:53-54` runs the second pass and checks the exit code, but never checks that the new contents replaced the old ones. A sentinel in the first package, absent after the force run, would prove it, and would catch a `--force` that silently kept stale files.

12. **The missing-input case asserts only nonzero.** `scripts/check-docling-save.sh:30` does not pin exit 1.

13. **`--dest` with spaces is untested.** Every check run uses `"$T/dest"` (`scripts/check-docling-save.sh:33,51,53`), so the quoting of `$DEST` is proven only for a path without spaces.

14. **The fake docling encodes the script's own assumption, not Docling's output.** It writes `<out>/<stem>.md`, `<out>/<stem>.json` and `<out>/<stem>_artifacts/` (`scripts/check-docling-save.sh:19-23`), which is what the script looks for (`scripts/docling-save:76-79`). Nothing in CI runs the script against a real Docling, so a naming or schema change in Docling keeps CI green and breaks real runs. The macOS job could run it against a real install, or the docs page could pin the Docling version the layout was measured against.

15. **The manifest schema is pinned in six of nine fields.** `scripts/check-docling-save.sh:45-47` asserts `pages`, `picture_links`, `picture_files`, `sha256`, `source_file` and `page_text`, but not `docling`, `created`, `ocr` or the meaning of `picture_files` above 1.

16. **The redaction scope is not pinned.** Nothing asserts that the Docling markdown is unredacted, so a reader cannot tell whether that is intended (risk 1) or an oversight, and a later change to redact it would not fail any test.

17. **No test proves the picture links resolve.** The check greps one link (`scripts/check-docling-save.sh:39`) but never checks that the file it names exists under `images/`, so a rewrite that points at a missing picture still passes.

## Follow-ups

1. **Decide the redaction scope before the docs call the package redacted.** Either mask the Docling markdown and JSON with cheapshot's maskers before writing them, or state plainly in the header line (`scripts/docling-save:107-110`) and the docs page (`site/src/content/docs/docling.md:55`) that only `report.ocr-pages.txt` is redacted and that an agent should prefer it for quoting. The second is cheaper and honest; the first is what a tool named after redaction should eventually do.

2. **Make the `--force` replacement atomic.** Copy into `"$DEST/.$NAME.tmp"` and `mv` it over the old folder (`scripts/docling-save:119-121`), so a failed copy leaves the old package in place.

3. **Validate `--name`.** Run it through the same slug filter as the default (`scripts/docling-save:60`) and refuse an empty result with exit 2, which closes risks 4 and the exit-code mismatch in one place.

4. **Make the artifact copy fail loudly.** `cp -R` and drop `|| true` (`scripts/docling-save:79`), so a missing or nested picture is reported rather than silently absent.

5. **Record what cheapshot actually did.** Keep its stderr in a log like Docling's (`scripts/docling-save:83`), print one line when it is absent (`scripts/docling-save:82`), and add its `--version` to the manifest (`scripts/docling-save:112-114`).

6. **Add the missing failure tests from the gap list**, in particular docling missing, docling failing, docling writing nothing, cheapshot present, and a `--force` sentinel. They are cheap and they cover the three failure paths the script already implements.

7. **Run the script once against a real Docling in CI, on the macOS job.** That is the only way to catch a layout change in Docling's output names, which the fake cannot.

## Verdict

sound with follow-ups.

The script does what its header says on the happy path, its quoting is correct for paths with spaces, and the failure paths it implements for a missing input and a missing Docling fail closed with the documented exit codes. A `--name` of `.` or `..` cannot delete anything, because `rm` refuses the dot operand. The follow-ups are the redaction scope (risk 1), the `--force` window (risk 2), `--name` validation (risk 4), and the missing failure-path tests (gaps 1 to 5). None of them loses data on the normal path, and none is a defect in the shell quoting the review was asked to check.
