# Docs check: product brief against the README (CHE-617)

Advisory only. Nothing was changed outside this file. Sources read in full:
`docs/product-brief.md` and `README.md`. Built at origin/main a63fa96d; current tree
origin/main e5a2ec19, where PR #230 rewrote the README lead (Claude Code first) and moved
most README lines. The review remapped every README citation to e5a2ec19 and rechecked each
claim there; `docs/product-brief.md` did not change between the two.

## Summary

The brief is a planning document dated 2026-09-12. Most of its build-order items are now
shipped and the README describes the shipped product, so the two files agree on the core
shape (two products on one engine, MIT CLI, brew install, universal macOS 13 build, ledger
location, MCP tools, the plugin bundling the MCP server, hook escape hatch). Five claims
disagree. One is stale wording from the plan: the plugin install command. Two are scope or
promise mismatches: the
hook now covers PDFs, and the README calls redaction best-effort while the brief promises
redaction first. Two are the license line in the formula and the paid-tier list, both of
which the README contradicts. Two claims the build listed as disagreements were struck in
review (see the end of "Disagreeing claims"). The rest of the brief's claims are either confirmed by the
README or simply not mentioned there (the v0.5.0 tag, the CI release workflow, the golden
suite, the status line and the SVG badge); those are listed as follow-ups, not as
disagreements, because an omission is not a contradiction.

## Agreeing claims

| Claim | Brief | README |
|---|---|---|
| Positioning sentence, word for word | `docs/product-brief.md:24` | `README.md:3` |
| Two products on one engine, app separate and private, CLI stays MIT | `docs/product-brief.md:5`, `:20`, `:22` | `README.md:100` |
| CLI is MIT | `docs/product-brief.md:20` | `README.md:100` |
| `brew install all-caps-dev/tap/cheapshot` | `docs/product-brief.md:31` | `README.md:10`, `:35` |
| Universal binary, macOS 13 target, Makefile build | `docs/product-brief.md:45`, `:178` | `README.md:37`, `:41` |
| `--text` stdin mode that redacts text, no OCR | `docs/product-brief.md:49` | `README.md:49` |
| Exit codes 0/1/2 (ok, input failed, usage error) | `docs/product-brief.md:46` | `README.md:53` |
| Bank numbers caught by the built-in rules | `docs/product-brief.md:47` | `README.md:57` |
| Provider keys and passwords added to the rules (the README does not name basic auth, Google keys or IBAN, though those rules exist in `Sources/CheapshotPortable/Redaction/Rule.swift:317` and `:453`) | `docs/product-brief.md:69` | `README.md:57` |
| `--cleanshot` falls back to ~/Desktop, the Dropbox fallback dropped | `docs/product-brief.md:48` | `README.md:48` |
| Ledger under ~/Library/Application Support/cheapshot/ | `docs/product-brief.md:48` | `README.md:82` |
| `npx cheapshot-mcp` shelling out to the binary, three tools and a ledger resource | `docs/product-brief.md:30`, `:60`, `:201` | `README.md:89`, `:92` |
| The plugin bundles the hook, a skill and the MCP server | `docs/product-brief.md:29`, `:205` | `README.md:20`, `:92` |
| `CHEAPSHOT_PASSTHROUGH` escape hatch | `docs/product-brief.md:58` | `README.md:18` |
| Hook denies the image Read and returns redacted text plus the savings | `docs/product-brief.md:28`, `:204` | `README.md:16`, `:18` |
| OCR text entering context as data is documented | `docs/product-brief.md:204` | `README.md:22` |
| On-device OCR, no network, no API cost | `docs/product-brief.md:24` | `README.md:30` |
| `--video` transcripts with ffmpeg | `docs/product-brief.md:10`, `:218` | `README.md:41`, `:62` |
| `--ledger --json` as the ledger's machine-readable form | `docs/product-brief.md:32`, `:61`, `:215` | `README.md:83` |

Two near misses that are not disagreements. The brief says the app must not shell out to
the CLI (`docs/product-brief.md:22`) while the README says the MCP server "shells out to
the same binary" (`README.md:92`); these are different targets, the app and the TypeScript
MCP server. The brief says the CLI is free (`docs/product-brief.md:9`) and the README says
the CLI stays MIT (`README.md:100`), which agrees.

## Disagreeing claims

### 1. Plugin install command

- Brief, `docs/product-brief.md:29`: "A Claude Code plugin bundling that hook, a generic
  SKILL.md, and an MCP server. One `claude plugin add`."
- Brief, `docs/product-brief.md:205`: "Plugin bundling hook + generic SKILL.md ... + MCP.
  One `claude plugin add`."
- README.md:11: "`claude plugin marketplace add all-caps-dev/cheapshot`"
- README.md:12: "`claude plugin install cheapshot@all-caps-dev`"

The README's install is two commands through the marketplace, not the single
`claude plugin add` the brief planned. The brief's command no longer exists in the
documented flow.

### 2. Hook scope: images only, or images and PDFs

- Brief, `docs/product-brief.md:28`: "A PreToolUse hook for Claude Code that intercepts
  `Read` on image files, denies it, and returns the redacted OCR text plus the token
  savings."
- Brief, `docs/product-brief.md:204`: "PreToolUse hook on Read for
  *.png|jpg|jpeg|webp|gif"
- README.md:16: "A `PreToolUse` hook on `Read` turns images and PDFs into redacted text
  plus one line on tokens saved."
- README.md:18: "A failed cheapshot run on an image denies the Read. `CHEAPSHOT_STRICT=1`
  does the same for PDFs and the other failures instead of passing pixels through."

The brief limits the hook to image extensions. The README extends it to PDFs and adds a
conditional deny: an image Read is denied on failure, PDFs and other failures pass the
pixels through unless `CHEAPSHOT_STRICT=1` (`README.md:18`). The brief's "denies it" is
narrower than the shipped rule.

### 3. Redaction promised first, or best-effort

- Brief, `docs/product-brief.md:24`: "on-device OCR that redacts secrets first and shows
  you the tokens it saved."
- README.md:5: "Redaction is best-effort: an OCR misread can leave a secret unmasked
  (CHE-207). Check CLI output before you share it; the plugin hook and MCP server hand
  text straight to the agent, so keep secrets off the screens you capture with them."

The README qualifies the promise the brief repeats verbatim at `docs/product-brief.md:24`
(and the README carries it at `README.md:3`): redaction runs before the text leaves the
tool, but an OCR misread can still leak a secret. The brief states no such caveat.

### 4. License in the Homebrew formula and the distribution appendix

- Brief, `docs/product-brief.md:54`: create the tap with the formula under the old
  source-available license, not MIT (the license id is left out here because
  `scripts/check-license.sh` fails any tracked file outside the brief that names it).
- Brief, `docs/product-brief.md:101`: "License is [the old source-available license, id
  left out as above] (the formula below must say that, not MIT)."
- README.md:100: "MIT. See [LICENSE](LICENSE). The Mac App Store app that will sit on
  this engine is a separate, private repo; the engine and the CLI stay MIT."

The brief's own decision at `docs/product-brief.md:20` says the CLI moves to MIT, but the
build order and the distribution appendix still instruct the formula to name the old license. The
README says MIT. The formula line and the appendix line are the stale ones.

### 5. The paid tier gates features the CLI gives free

- Brief, `docs/product-brief.md:10`: "Paid tier: **$4.99 for a 2-year rolling license**,
  gating `--video` transcripts, ledger history, clipboard guard, custom redaction rules."
- README.md:62: "`cheapshot --video screen.mp4`"
- README.md:78: "`cheapshot --ledger              # cumulative savings across every run`"
- README.md:50: "`cheapshot --clipboard              # the copied image or file, always
  redacted; never clipboard text`"
- README.md:57: "Add your own rules with `cheapshot --rules my-rules.json shot.png`."
- README.md:100: "the engine and the CLI stay MIT."

All four items the brief lists as paid are documented as free CLI features in the README.
The brief means the Mac App Store app's tiers, but the sentence names CLI flags
(`--video`), so read on its own it says those flags are gated. The README makes the CLI
unconditionally free. Either the gates are app-only (and the brief should say so) or the
list is stale.

### Struck in review

- **"The plugin bundles the MCP server" (was 2).** At e5a2ec19 the README agrees with the
  brief: "The plugin also ships a skill ... and an MCP server (`plugin/.mcp.json`, pinned to
  `cheapshot-mcp@0.1.4`)" (`README.md:20`) and "the Claude Code plugin already bundles it"
  (`README.md:92`). PR #230 added both lines; the claim was true only of the a63fa96d README.
  Moved to "Agreeing claims".
- **"Pasted images are no longer a manual step" (was 4).** False. `README.md:83` names a
  `prompt_hook` ledger category ("text added beside a pasted image"), but the shipped plugin
  registers no hook that adds text to a pasted image: `plugin/hooks/hooks.json` wires only the
  Read hook and the warm-up, and the warm-up skips prompts that carry or name an image
  (`README.md:19`). So the brief's "Pasted screenshots stay a manual step"
  (`docs/product-brief.md:40`) still holds for the plugin.

## Follow-ups

1. **Update the plugin install instructions.** Replace "One `claude plugin add`" at
   `docs/product-brief.md:29` and `:205` with the two commands at `README.md:11-12`.

2. **Update the hook description.** `docs/product-brief.md:28` and `:204` should say
   images and PDFs, and should record the conditional deny, `CHEAPSHOT_STRICT=1`,
   `cheapshot allow` and the warm-up that `README.md:16-19` describe.

3. **No change to the pasted-image risk.** Struck in review: `docs/product-brief.md:40`
   still describes the shipped plugin (see "Struck in review" above).

4. **Fix the license lines.** `docs/product-brief.md:54` and `:101` should say MIT, to
   match `README.md:100` and the decision already taken at `docs/product-brief.md:20`.

5. **Decide the paid-tier list.** Check `docs/product-brief.md:10` against the free CLI
   at `README.md:50`, `:57`, `:62` and `:78`. If the gates are app-only, say that in the
   sentence; if not, remove the four items.

6. **Add PDF support to "What the product actually is".** The brief's list at
   `docs/product-brief.md:26-32` never mentions PDFs, while the README documents
   `--pages`, `--force-ocr` and the OCR/text-layer rule (`README.md:67-73`) and the hook
   covers PDFs (`README.md:16`).

7. **Check the ledger surfaces the README omits.** The brief promises a status line
   segment, a local SVG badge and a weekly summary (`docs/product-brief.md:32`, `:61`,
   `:215`). `README.md:75-84` documents the ledger commands but none of those three. The
   status line did ship (`plugin/scripts/cheapshot-statusline.sh`, set up in
   `docs/release-phase3.md:42-51`), so the README is incomplete on that one; the badge and
   the weekly summary are not in the README.

8. **Carry the beta warning into the brief.** `docs/product-brief.md:24` repeats the
   positioning line with no qualification; `README.md:5` adds the best-effort redaction
   warning. The brief should carry the same caveat.

9. **The TCC note the brief asked for is still absent.** `docs/product-brief.md:183`
   asked for "One README line" about Terminal/iTerm prompting once for ~/Desktop or
   ~/Documents. The README has no such line.

10. **Fix the stale citation.** `docs/product-brief.md:80` cites `README.md:21` for the
    deployment-target problem; at e5a2ec19 the universal macOS 13 build sits at
    `README.md:37` and `:41`, and the fix it describes is shipped.

11. **Reconcile the brief's own paid decision.** Appendix 03 says "Do not go paid"
    (`docs/product-brief.md:196`) and "Paid is a bad idea" (`docs/product-brief.md:218`),
    which the decision at `docs/product-brief.md:5-10` overrides for the app. The brief
    should mark the appendix verdict as superseded so a reader does not take it as
    current.

12. **Check the version claims.** The brief tags v0.5.0 (`docs/product-brief.md:55`) and
    the README pins MCP 0.1.4 (`README.md:89`); neither file states the current CLI
    version. Confirm the tag and add the CLI version to the README if it is stable.

13. **Check `--lang` and language correction.** The brief lists `usesLanguageCorrection =
    false` and `--lang` as later work (`docs/product-brief.md:69`). Neither appears in
    the README. Language correction is now configurable and off in some paths
    (`Sources/CheapshotCore/OCR/OCR.swift:151`, `:192`, `:385`); no `--lang` flag appears in
    `Sources/`. Mark the first as done in the brief and keep `--lang` as planned work.
