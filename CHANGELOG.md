# Changelog

Notable changes to the cheapshot binary, the Claude Code plugin and cheapshot-mcp. Versions follow semver. Dates are UTC.

## Unreleased

### Security

- Plugin 0.1.3: the Claude Code hook names `cheapshot mask` only on a binary of 0.6.1 or later. It reads the `version` field of the `--json` run it already makes; below 0.6.1, or when the version is missing, not a string or not a plain `X.Y.Z` (build metadata such as a `make build` stamp is ignored; a pre-release counts only above 0.6.1), it fails closed. The user is told to `brew upgrade all-caps-dev/tap/cheapshot` before asking for a masked copy and is still offered `cheapshot allow`; the model gets the ask-the-user line in place of the mask line, and the plugin skill's rule 2 now tells the model to run mask only when the hook named it. The hook also refuses the allow entry a mask run writes when `cheapshot --version` is below 0.6.1 (or unknown): the entry is used up, the Read is denied with the normal redacted text, and the user is told to update and re-run mask, so when the hook's own `cheapshot` is below 0.6.1, a mask run anyway (from memory, the docs or an old hint) no longer gets its copy to the model (the check reads the binary on the hook's PATH at Read time, not the one that wrote the entry). Together these close the gap in the first 0.6.1 Security bullet for plugin users still on a v0.6.0 binary. cheapshot-mcp unchanged.

### Clipboard

- New `cheapshot --clipboard` (NOV-155): reads the one file copied in Finder (image or PDF), else the image on the clipboard (PNG, TIFF, JPEG or HEIC), and prints the redacted text with the same text, counts, JSON and ledger line as a file read. In `--json` the entry has `"file": "clipboard"` and `"source": "image"` or `"file_url"`; a copied PDF puts its hash and page count under `"document"`, never its path. Clipboard text is never read (use `pbpaste | cheapshot --text -`), the clipboard is never written, and `--raw`, files, `--pages` and the other input modes are usage errors with it. Blank text is a failure, stricter than a file read: exit 1, or the new exit 3 when a screenshot-like image is still blank after the retry (likely a cold start). macOS only.
- New `--clipboard-out` with `--clipboard` (CHE-86, CHE-87): puts the result back as the clipboard's only item, the same type as the input. An image (copied bytes or a copied image file) goes back as a masked PNG from the same masker as `cheapshot mask` (redacted and low-confidence lines painted black, metadata chunks dropped); a copied PDF goes back as its redacted text. Nothing is written when the read fails or is blank, when the clipboard changed during the read, or when masking hits an error (exit 1), or when OCR cannot prove the masked copy safe (exit 3: a blank screenshot, likely a cold start, so try again; or risky text still showing after three mask rounds, which a retry usually repeats). Exit 1 and 3 always mean the clipboard was left untouched, except a failed write, whose message says the original is gone; once the clipboard is written the run exits 0, so the `--json` result is built before the write. `--min-conf` can only raise the floor with it. Clipboard history tools and Universal Clipboard may still hold the original.

### Redaction

- An empty Cookie pair no longer stops the Cookie rule (CS-05 gap 1). In `Cookie: foo=; sid=<value>` the first pair had no value, so nothing on the line matched and every later value was left in the clear. An empty or `""` value is now read and kept, and the chain goes on to the next pair. The line is now read exactly as one with a non-empty first pair (`foo=bar;`) already was, including that rule's known limits. Known side effect, tracked as strict expected failures in `RedactionGapTests`: past an empty first pair, a cookie value the rule refuses (such as a URL) can swallow a nested `Cookie:` start and leave the value after it in the clear, and a cookie value can split a card number before CARD runs, leaving its last ten digits.

### Redaction

- An `sk-` key made of short lowercase words (`sk-my-super-secret-litellm-key`, a LiteLLM-style proxy key) is redacted when a key word comes right before it (CS-05 gap 5): `Your key sk-...`, `token sk-...`, `Your API key is: sk-...`, `api_key: \`sk-...\``, `environ["OPENAI_API_KEY"] = "sk-..."`, `openaiKey = "sk-..."`, `openAIKey`, `OPENAI_KEY_DEV=sk-...`. It is labelled OPENAI_KEY, or SECRET where the SECRET assignment rule takes it first. The CSS-class veto kept every key of that shape before. A CSS class such as `.sk-cube-grid-container-wrapper`, one in an HTML class list, and `--key-color: sk-...` are still left alone. A placeholder a builtin rule wrote (`password=[SECRET] sk-cube-...`) is not read as a key word; any other bracketed label is (`[API_KEY] sk-...`, `LITELLM [MASTER_KEY] sk-...`, `[TOKEN] sk-...` are redacted).
  - Known, not changed: one key per key word, so a second lowercase-word key later on the same line (`key sk-a-... sk-b-...`) is not redacted. ` - `, `->` and `→` between the key word and the key are not accepted as separators.

### Redaction

- A custom rule whose pattern spans two lines now matches across a code-fence line (CS-05 gap 4). The text output puts a ```` ``` ```` line after a fenced (monospaced) run, so a `--rules` pattern such as `creds-begin\n[0-9a-f]{20}` never matched when the fence fell between its lines, and the secret stayed in the text. Each custom rule also reads the text with its fence lines taken out, twice: alongside its own pass, on the same text that pass reads, so it reads the same text as without a fence even when a builtin would later replace its first line (an email, a `-----BEGIN ... PRIVATE KEY-----` header) or its own pattern would take the fence line as its next line (`\S+`, `.+`), and again after every rule. Any new hit from either reading is replaced: one that crosses a fence (fence line included) or one that only looks across it (a lookbehind). The early hits are replaced last, so a custom rule never takes a builtin's cue (`password`) away before that builtin has read it, and a builtin token they cover is folded into theirs with its count taken back, so a covered key counts once (KEYBODY, not KEYBODY plus PRIVATE_KEY). `cheapshot mask` reads the lines on either side of an OCR'd fence line together too, so such a hit is painted, not only counted. Builtins never cross a line and are unchanged. Known and not changed: the `--json` `lines` array still falls back to per-line redaction when a rule eats a newline, so such a rule's secret can remain there.

## 0.6.1 (unreleased)

Safety fixes: the Claude Code hook fails closed when OCR fails or reads blank and no longer trusts the extension alone to decide a file is a PDF; `cheapshot mask` writes 0600 copies and refuses a blank screenshot. Ships with plugin 0.1.2 (the hook changed) and cheapshot-mcp 0.1.3 (unchanged). PRs [#21](https://github.com/all-caps-dev/cheapshot/pull/21) to [#30](https://github.com/all-caps-dev/cheapshot/pull/30).

### Security

- Upgrade the binary before following the hook's mask hint. Plugin 0.1.2 reaches users when it is merged, before the 0.6.1 binary. On a v0.6.0 binary, run `brew upgrade cheapshot` before following the hook's `cheapshot mask` hint on a blank screenshot: a v0.6.0 `mask` copies the original unmasked image and allows it for Read.
- The Claude Code hook fails closed on images in default mode too ([#21](https://github.com/all-caps-dev/cheapshot/pull/21), NOV-160). A failed OCR run on an image (missing binary, non-zero exit, empty, truncated or non-JSON output, results not an array) denies the Read, as strict mode already did; the user message says how to fix the install or use `cheapshot allow` (or `CHEAPSHOT_PASSTHROUGH=1` when the binary is missing), and the model's reason names neither. A missing `jq` also denies an image Read in every mode (without `jq` the file type comes from the extension in the raw request), and a path starting with `-` is no longer passed as pixels: the hook hands it to the binary after `--`, and the commands it prints for the user spell such a path absolute, which a `cheapshot allow` entry then matches. In default mode an image that does not exist (the binary says `no such file` and there is no file) is let through so the Read reports the missing file; one that exists but will not decode stays denied. PDFs and a PDF over 20 pages keep the old default.
- The Claude Code hook honours `ocr_status` and `retried` ([#21](https://github.com/all-caps-dev/cheapshot/pull/21), NOV-160). An image with no text is passed as pixels only when the binary reports `"empty"` without a retry, with text `""` and `screenshot_like` false or absent (a photo or small image). A screenshot still empty after the retry, a missing or malformed status, and any empty image from a binary that does not report `ocr_status` (builds before v0.6.0's cold-start retry, including dev builds that call themselves 0.6.0) are denied in every mode, with `cheapshot allow` and `cheapshot mask` named to the user only. Text found after a retry is returned with a note that some lines may be missing.
- The hook decides "this is a PDF" from the binary's result and the file name together, not the extension alone ([#26](https://github.com/all-caps-dev/cheapshot/pull/26), CS-03). PDF handling needs every result entry to carry a whole-number `source.pages` of at least 1, no `ocr_status` or `retried`, and a name ending in `.pdf` (any case). Anything mixed, malformed or ambiguous, such as a PDF-shaped result for a `.png`, is treated as an image with an unknown OCR status: denied when empty, flagged as possibly missing lines when it has text. A `.pdf` that gets image handling is told to ask the user, not to run `cheapshot mask` (which refuses PDFs).
- `cheapshot mask` writes its copy with mode 0600, in the default folder and at `--out` alike ([#27](https://github.com/all-caps-dev/cheapshot/pull/27), CS-18). An `--out` file used to get the umask default, usually 0644, so a script or another account that read it from there will now get a permission error. Each run without `--out` deletes copies in the default folder older than 1 hour; an `--out` folder is never swept. Mask now refuses to run when `$TMPDIR/cheapshot-masked/` is a symlink, not a folder, owned by another user, or not mode 0700; the error gives the `chmod` that fixes it.
- `cheapshot mask` refuses to write a copy or add an allow entry when a screenshot-like image reads blank ([#29](https://github.com/all-caps-dev/cheapshot/pull/29), CHE-24). Mask now uses the read path's checked OCR, cold-start retry included, and exits non-zero (with the usual `--json` error object) when the status is anything but `ok`. A blank photo-like or small image behaves as before.

### Changed

- SVGs always render at 1x ([#22](https://github.com/all-caps-dev/cheapshot/pull/22)). On a Retina Mac the AppKit fallback used to render them at 2x, so small text in an SVG may OCR differently than in 0.6.0.
- The read pipeline moved from the CLI into CheapshotCore, and platform-neutral code (ledger, layout, redaction, tokens) into a new CheapshotPortable target ([#22](https://github.com/all-caps-dev/cheapshot/pull/22), [#23](https://github.com/all-caps-dev/cheapshot/pull/23)). A parity harness against a frozen copy of the 0.6.0 CLI shows no other output change.

### Docs

- The `--json` payload is documented on the use and MCP pages: `results[]`, `lines[]` with `bbox` and `confidence`, error entries, `ocr_status` / `retried` / `screenshot_like`, the PDF shape and a sample ([#25](https://github.com/all-caps-dev/cheapshot/pull/25), CS-92a). The 0.6.0 heading got its release date ([#24](https://github.com/all-caps-dev/cheapshot/pull/24)).

### Tests and CI

- CheapshotCore builds and tests on iOS (a new `ios-core` job on an iPhone Simulator) and the portable target on Windows (a new `windows-core` job that gates on the redaction tests and the golden cases) ([#22](https://github.com/all-caps-dev/cheapshot/pull/22), [#23](https://github.com/all-caps-dev/cheapshot/pull/23)).
- Red tests for five redaction gaps found in the 0.6.0 reviews, held as strict expected failures so the suite goes red when one is fixed ([#28](https://github.com/all-caps-dev/cheapshot/pull/28), CS-05). The gaps are still open in this release: an empty first Cookie pair, a TOKEN value ending in a period, a two-line custom rule split by a code fence, and an `sk-` key made of lowercase words (the `this.`/`self.`/`config.` prefix case already passes).
- The 100,000-character redaction timing test allows 2.0 s on macOS runners, up from 1.0 s, after three CI misses at 1.0 to 1.15 s ([#30](https://github.com/all-caps-dev/cheapshot/pull/30)).

## 0.6.0 (2026-11-26)

Security hardening from Fleet #290 and a larger redaction rule set from Fleet #319. Ships with cheapshot-mcp 0.1.3 and plugin 0.1.1. PRs [#15](https://github.com/all-caps-dev/cheapshot/pull/15) and [#16](https://github.com/all-caps-dev/cheapshot/pull/16).

### Security

- Flag injection fixed. A path such as `--raw` passed to `cheapshot_ocr` could switch redaction off and read any text file the user can read. cheapshot-mcp now refuses any path, `newest.dir` or video path that starts with `-`, and the binary treats `--` as the end of options (`cheapshot [options] -- <file> ...`). Help and version are only read before `--`.
- Raw needs a person. cheapshot-mcp refuses `raw: true` unless `CHEAPSHOT_ALLOW_RAW=1` is in the server's environment. The hook's deny reason no longer tells the model to run `cheapshot allow`; the command goes to the user in a systemMessage, shell-quoted.
- `cheapshot allow` needs a terminal. It refuses to run unless stdin and stdout are a terminal and it holds the foreground process group, so `allow < /dev/tty` from an agent's shell is refused. This is a speed bump, not a sandbox.
- Strict hook mode. `CHEAPSHOT_STRICT=1` makes the Claude Code hook deny on every failure, including a missing jq and a path that starts with `-`. Default mode still fails open, and now says so in a systemMessage instead of stderr only.
- The plugin pins an exact cheapshot-mcp version, and `scripts/check-plugin.sh` fails when the pin, the marketplace version and the plugin version disagree.

### Redaction

- 24 new rules. Provider keys: ANTHROPIC_KEY (its own label; `sk-ant-` used to report as OPENAI_KEY), GITLAB_PAT, STRIPE_KEY, SLACK_WEBHOOK, DISCORD_WEBHOOK, NPM_TOKEN, PYPI_TOKEN, HF_TOKEN, TAILSCALE_KEY, ONEPASSWORD_TOKEN, ONEPASSWORD_SECRET_KEY, OP_REF, GOOGLE_API_KEY, GOOGLE_OAUTH_SECRET, TWILIO_KEY, AZURE_CLIENT_SECRET, VAULT_TOKEN. Credentials in context: URL_CREDS, BASIC_AUTH, SECRET (the value after `password=`, `api_key:` and similar, with placeholders and code references left alone). Other: PRODUCT_KEY, IBAN (mod-97 checked), international PHONE (E.164 digit count), PGP private key block. Wider AWS_KEY, OPENAI_KEY and SLACK_TOKEN prefixes.
- Built-in rules run in linear time. A 100,000-character line redacts in well under a second.
- Post-merge review fixes. TOKEN catches 20 to 31 character mixed-case secrets (about 91%, was 0 to 18%) with a length-scaled entropy bar and shape checks that keep identifiers, filenames and versions out. URL_CREDS takes an empty username (`redis://:pw@host`). JWT and URL_CREDS were quadratic on adversarial lines (16 s at 100,000 characters) and now take about 0.1 s. SECRET catches `--password X`, `-p X` after sshpass, docker/podman login and mysql (`-pX`), `curl -u user:pass`, aligned gaps of up to 40 spaces or tabs, a tab separator, and `Authorization: token <value>`. Every value on a `Cookie:` line and the first on a `Set-Cookie:` line is redacted, URL-encoded tails included. Fewer false positives: `response.data.token`, `142/150`, `viewBox="0 0 24 24"` (IPV4) and `sk-` CSS classes (OPENAI_KEY) stay as written.
- Rules lookup. Extra rules come from `--rules`, then `$CHEAPSHOT_RULES`, then `rules.json` next to the ledger. A named rules file that is missing or broken fails the run; a broken default `rules.json` is skipped with a warning and the built-in redaction stays on.

### OCR

- Cold-start retry. On some cold starts (macOS `aned` compiling Vision's models twice under contention) the accurate recognizer returned no lines, or dropped lines, with exit 0, and callers took the empty text for a photo and sent the pixels. A screenshot-like image (at least 200 x 200 px and mostly flat colour) that reads as empty, or a cold pass (over 3 s) that comes back under 85% of a fast-recognizer line count, is now OCR'd once more in the same process, where the models are already compiled. Each image result in `--json` carries `"ocr_status": "ok" | "empty"`, `"retried"` and `"screenshot_like"`; `"empty"` with `"retried": true` means a screenshot that still read blank, not a photo, and stderr says so. The fast recognizer is only counted, never output, since it misreads IPs past redaction.

### Ledger

- Each line gains `raw` (true on `--raw` runs) and `passthrough_reason`.
- The hook records each pass-through with `cheapshot --note-passthrough`. `--ledger` reports `raw_runs` and `passthroughs` and keeps pass-through lines out of the savings.

## 0.5.0 (2026-11-04)

First public release: universal binary signed with Developer ID and notarized, Homebrew tap `all-caps-dev/tap/cheapshot`.
