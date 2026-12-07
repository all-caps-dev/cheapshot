# Advisory review: PR #13, site: lead the home and intro pages with any LLM reading images as text

Reviewed commit: `e7fa73d684ce786b865ba8ec8f76464c7ca68c75`, "site: lead the home and intro pages with any LLM reading images as text (#13)", 2026-11-05.
Scope: advisory only. Read-only; this document changes no source. It is a static read of the commit and of the tree at `a63fa96d`; the morning review rechecked every risk against current origin/main `e5a2ec19` and says where each one stands there. Line numbers are the post-commit lines of the files in the diff. Where a later commit changed a file under review, that is said in the text. No page was rendered and no build was run for this review.

## Summary

PR #13 is a docs and stylesheet change. It rewrites the home page (`site/src/content/docs/index.mdx`) and the introduction page (`site/src/content/docs/introduction.mdx`) to lead with "any LLM, vision or not" instead of "your coding agent", moves installation to its own page (`site/src/content/docs/install.md`) with a sidebar and header entry (`site/astro.config.mjs:28`, `site/astro.config.mjs:52`, `site/src/i18n/ui/en.json:3`, `site/src/i18n/ui/en.json:19`), restores the theme's readable doc width and gives the landing page its own wider cap (`site/src/styles/custom.css:10-11`), documents the hook's `jq` requirement (`site/src/content/docs/claude-code.md:47-48`), and adds `jq` to the Homebrew formula (`packaging/homebrew/cheapshot.rb:8`). No Swift, no shell, and no redaction or masking code is touched, so nothing can redact or paint less than main.

The change is sound in structure and the pages it adds are well written. Two user-facing claims do not match the product: the hero note narrows the supported Macs to "made after 2019" (`index.mdx:24`) when the real floor is macOS 13 on any Mac that runs it (`install.md:8`, `cheapshot.rb:9`), and the hero headline promises "Keep your secrets safe!" (`index.mdx:6`) while the caution directly below it says redaction is best-effort, not a guarantee (`index.mdx:54-56`). The site-wide meta description was left on the old "coding agents / words, not pixels" framing (`astro.config.mjs:17`), so the one string that search engines and link previews show did not move with the rest of the copy.

## What changed

1. **Home page copy and hero.** New description, hero title and tagline (`index.mdx:3`, `index.mdx:6-7`), a support line under the buttons (`index.mdx:24`), button classes for colour (`index.mdx:12-13`, `index.mdx:18-19`), rewritten cards (`index.mdx:28-35`, `index.mdx:36-42`), and a redaction caution aside (`index.mdx:54-58`).

2. **Introduction page rewrite.** New title and description (`introduction.mdx:2-3`), a tip aside (`introduction.mdx:12-16`), the no-text and `cheapshot allow` behaviour (`introduction.mdx:18-21`), a link to the new install page (`introduction.mdx:26`), a per-turn savings table (`introduction.mdx:45-50`), and a section on models without vision (`introduction.mdx:68-74`). The old Requirements, Homebrew and Build from source sections moved out of this page.

3. **New install page.** Requirements list (`install.md:6-17`), Homebrew install (`install.md:19-25`), an "ask your agent" prompt block (`install.md:27-44`), and a build-from-source block (`install.md:46-58`).

4. **Navigation and redirect.** `install` added to the sidebar (`astro.config.mjs:28`) and to the header nav (`astro.config.mjs:52`), with labels (`en.json:3`, `en.json:19`). The old `redirects: { '/install/': '/cheapshot/introduction/' }` entry was removed, which is correct now that `install.md` exists: `/cheapshot/install/` serves the new page instead of bouncing to the introduction.

5. **Hook documentation.** The `jq` requirement is now stated among the pass-through conditions (`claude-code.md:47-48`), the deny-reason example is fenced as `text wrap` (`claude-code.md:34`), and the pasted-image note says automatic handling is being worked on (`claude-code.md:76-77`).

6. **MCP page.** The "not published yet" paragraph is replaced with "published to npm as `cheapshot-mcp`" (`mcp.md:11-13`). At the commit, `mcp/package.json` is 0.1.1 and the publish workflow runs on `mcp-v*` tags (`.github/workflows/npm-publish.yml:9-10`), so the claim is consistent with how the package ships.

7. **Stylesheet.** Doc pages return to `--content-max-width: 40rem` and the landing page gets `--landing-max-width: 64rem` (`custom.css:9-12`), plus hero spacing, button colour and GitHub-button icon order (`custom.css:31-73`).

8. **Formula.** `depends_on "jq"` (`cheapshot.rb:8`), which makes a brew install of cheapshot bring the hook's JSON parser. The formula still points at the v0.5.0 release asset (`cheapshot.rb:4`), so the dependency reaches the tap only when the formula is rendered for a release.

## Risks

1. **The hero support line is narrower than the product.** `index.mdx:24` says "Runs on any Mac made after 2019 running macOS 13 or later." macOS 13 Ventura runs on the MacBook Pro 2017, iMac 2017, MacBook Air 2018 and Mac Pro 2019, among others, so "made after 2019" excludes several machines that the binary supports; `install.md:8` states the floor correctly as macOS 13 or later, and `cheapshot.rb:9` encodes the same floor as `depends_on macos: :ventura`. "Any Mac" also sits awkwardly beside "Intel is best-effort" (`install.md:9`, `install.md:25`). This is the one factual claim on the home page that a supported user can disprove by installing. Still live at `e5a2ec19` (`index.mdx:24`).

2. **The hero promise and the caution below it disagree.** The title says "Keep your secrets safe!" (`index.mdx:6`), and the aside 48 lines later says "Redaction is best-effort, not a guarantee" (`index.mdx:54-56`). The aside is honest and the title is the marketing line, but a reader who stops at the hero has been promised more than the engine delivers. The home page tagline uses the softer "redacts secrets before the text leaves it" (`index.mdx:7`), which is consistent with the engine; the hero title could match it. Still live at `e5a2ec19` (`index.mdx:6`).

3. **The site-wide description was not updated.** `astro.config.mjs:17` still reads "On-device OCR for coding agents: the words on your screen, not the pixels, with secrets redacted first." That string feeds the default meta description and link previews for every page, so the PR's goal (lead with any LLM, not a coding agent) is not carried into the one string that leaves the site into search results and chat unfurls. The page-level descriptions did change (`index.mdx:3`, `introduction.mdx:3`), so the site now has two voices. Still live at `e5a2ec19` (`astro.config.mjs:17`).

4. **The primary call to action skips the new page.** "Get started" links to `/cheapshot/introduction/` (`index.mdx:10`), not to `/cheapshot/install/`, and the introduction's install link is its own line in a paragraph (`introduction.mdx:26`). A first-time visitor who wants to install is two clicks from the page that was just built for it, while the header nav entry (`astro.config.mjs:52`) is one. Either is defensible, but the hero button is the strongest affordance on the page and it points away from install.

5. **The requirements text repeats and can drift.** The PR moved the platform, `ffmpeg`, Node and Xcode requirements out of `introduction.mdx` into `install.md:6-17`, so the introduction no longer duplicates them; the repeats that remain are the Intel caveat, stated twice on the install page (`install.md:9`, `install.md:25`), and the `jq` requirement, stated on the install page and in the hook docs. `check-site.sh` pins page builds and the 1,018 figure (`scripts/check-site.sh:13-16`, `scripts/check-site.sh:31`) but nothing pins the requirement text, so a later change to Node's minimum, or to `jq`'s status, has to be made in the install page and in the hook docs (`claude-code.md:47-48`) with no gate to catch a mismatch.

6. **The formula change had no test at the commit.** `depends_on "jq"` (`cheapshot.rb:8`) is exactly the kind of change `scripts/check-formula.sh` exists to pin, but at `e7fa73d6` that script contained no `jq` assertion; the assertions now in it (lines 9-10 and 17 of the current script) arrived with #93, "release: prepare 0.6.6 and plugin 0.1.5, and get jq into the Homebrew tap". So at the commit, nothing would have failed if the line were dropped. It is covered today.

7. **The OpenRouter figure is dated and unpinned.** `introduction.mdx:70-72` cites "On 2026-11-05, OpenRouter's model list showed 144 of 454 models with no image input." That is true of one day's snapshot and will drift; no test pins it (the only pinned number in `check-site.sh:31` is the 1,018 ledger figure). A reader in six months sees a stale count presented as current.

8. **The 4,800-token figure is right, but its first mention omits why.** (Corrected in the morning review: the draft called the "Claude 4.7 and later" qualifier unbacked noise.) Claude's vision docs (https://platform.claude.com/docs/en/build-with-claude/vision, "Resolution and token cost") downscale an image past the model's limit: Claude 4.7 and later cap it at 2,576 px on the long edge and 4,784 tokens, older models at 1,568 px and 1,568 tokens. So the qualifier at `introduction.mdx:52` is backed, and a 4 MP screenshot is about 4,784 tokens on 4.7 and later. The gap is at `introduction.mdx:31-33`, which says a 4 MP capture "is about 4,800 tokens" right after the `(width x height) / 750` formula (about 5,333 for 4 MP) with neither the cap nor the model qualifier, so it reads as an arithmetic slip. Still live at `e5a2ec19` (`introduction.mdx:31-33`). Severity: low.

9. **The page title and the navigation label diverge.** The introduction's title is now "The words in an image are often all your agent needs" (`introduction.mdx:2`), while the sidebar and header labels stay "Introduction" (`en.json:2`, `en.json:18`). Starlight renders the frontmatter title as the page H1, so a screen reader user navigating by landmark hears one thing in the nav and another in the heading. Not wrong, but worth a deliberate decision rather than an accident.

10. **The new button colours are outside the contrast gate.** The gate reads only `--foreground` and `--background` out of the emitted theme block and checks those pairs (`scripts/check-site.sh:47-52` at the commit), plus the recorded hex pairs in `docs/site-colors.txt` (`scripts/check-site.sh:64-66`). The hero buttons set near-black `#0a0a0a` on the orange token (`custom.css:52-54`) and `--foreground` on an 18% purple tint (`custom.css:59-63`), and neither pair is measured anywhere. Both look likely to pass AA, but "likely" is the whole problem with an unmeasured pair.

11. **The caution aside is not an error state.** It is a Starlight `Aside type="caution"` (`index.mdx:54`), which is the right component, but it sits after three cards that each sell a saving, so the qualification lands at the bottom of the page. Nothing in the page's structure carries it upward; risk 2 is the same tension seen from the other end.

## Test coverage

What exists at the commit:

1. `scripts/check-site.sh` builds the site and fails when any page in `src/content/docs` does not produce HTML (`scripts/check-site.sh:13-16`), so `install.md` is covered by the page list, and an unknown sidebar slug fails the Starlight build, which covers `astro.config.mjs:28`.
2. The pinned figure still passes: `check-site.sh:31` requires `1,018` in both `index.mdx` and `introduction.mdx`, and the PR keeps it at `index.mdx:29` and `introduction.mdx:34`. The savings table at `introduction.mdx:45-50` is arithmetically consistent (1,018 and 37, scaled by 1, 10, 50 and 100, with the difference in the last column).
3. Alt-text gates (`scripts/check-site.sh:18-19`) are unaffected: no image is added or removed.
4. The contrast gate covers the theme body text, not the new buttons (risk 10).
5. The docs site workflow runs `check-site.sh` on any push to `main` that touches `site/**` or the gate's own inputs (`.github/workflows/pages.yml:3-7`, `.github/workflows/pages.yml:25-26`), so all of the above runs on merge, not on the PR.

Gaps:

1. **No test asserts that install is in the sidebar or the header nav.** A slug typo fails the build, but a missing entry, a wrong label or an entry in the sidebar only does not fail anything. `astro.config.mjs:28` and `astro.config.mjs:52` are checked only by a human eye.
2. **No anchor check.** `introduction.mdx:10` links to `#models-that-cant-read-images` (heading at `introduction.mdx:68`), and `index.mdx:57` links to `/cheapshot/redaction/#what-redaction-does-not-promise` (heading at `redaction.md:75` at the commit, `:219` at `e5a2ec19`). Both resolve today; nothing would catch a renamed heading.
3. **No test pins the install requirements.** `install.md:12-17` (ffmpeg, Node 22, jq, Xcode) is prose only. If the hook's `jq` handling or the MCP server's Node floor changes, the install page can go stale silently. The `jq` sentence at `claude-code.md:47-48` was accurate at the commit, because the hook then exited 0 silently when `jq` was absent (`plugin/hooks/cheapshot-read.sh:9` at `e7fa73d6`); #21 later made a missing `jq` deny image reads, and the current `claude-code.md:56-57` reflects that. So this pair of claims has already drifted once and nothing caught it.
4. **No test covers the formula's `jq` line at the commit** (risk 6). It is covered now.
5. **No test covers the OpenRouter count or the 4,800-token figure** (risks 7 and 8). Both are prose facts.
6. **No test renders the hero note.** `index.mdx:24` is a raw `<p>` in MDX with no component semantics, and the claim it carries is not checked against `install.md:8` or `cheapshot.rb:9` (risk 1).

Nothing in this PR touches redaction or masking code, so the "never redact or paint less" rule is satisfied by construction: the diff is site content, a stylesheet and one formula line.

## Follow-ups

1. Change the hero note to "any Mac that runs macOS 13 or later" and drop "made after 2019" (`index.mdx:24`), so it matches `install.md:8` and `cheapshot.rb:9`.
2. Bring the site-wide description at `astro.config.mjs:17` onto the same any-LLM framing as `index.mdx:3`, since that is the string that leaves the site.
3. Either point "Get started" at `/cheapshot/install/` (`index.mdx:10`) or move the install link to the top of the introduction (`introduction.mdx:26`), so the primary action and the install page agree.
4. Add a `check-site.sh` assertion that the built HTML for `/cheapshot/install/` exists and that the sidebar and header contain the install entry (`astro.config.mjs:28`, `astro.config.mjs:52` at the commit; PR #14 inserted five lines at `astro.config.mjs:19-23`, so they are `:33` and `:57` at `e5a2ec19`), and a link/anchor check for `introduction.mdx:10` and `index.mdx:57`.
5. Add the hero button colour pairs to `docs/site-colors.txt` and the contrast gate, so `custom.css:52-54` and `custom.css:59-63` are measured like the theme body text.
6. Keep the requirements list in one place. If `install.md:6-17` is the canonical list, have the hook page link to it for `jq` instead of restating it, and state the Intel caveat once (`install.md:9`, `install.md:25`).
7. Either drop the OpenRouter count from `introduction.mdx:70-72` or state the date as a snapshot, and give the first 4,800-token mention at `introduction.mdx:31-33` the same "Claude 4.7 and later" qualifier as `:52`, plus one clause on the 4,784-token per-image cap, so it no longer reads as a slip against the formula.
8. Bring the hero title in line with the caution below it (risk 2): replace "Keep your secrets safe!" (`index.mdx:6`, still live at `e5a2ec19`) with wording in the spirit of the tagline at `index.mdx:7` ("redacts secrets before the text leaves it"), such as "redacts secrets before the text leaves your Mac", so the hero does not promise more than `index.mdx:54-56` allows.

## Verdict

sound with follow-ups.

The PR does what its subject says: the home and introduction pages lead with any LLM, install is its own page, and the doc pages return to a readable width. No code path, no redaction rule and no masking output is touched, so the change cannot regress what is hidden. The two items worth fixing before this copy is quoted anywhere are the support line that narrows the Mac list (`index.mdx:24`) and the hero promise that the page itself qualifies 48 lines later (`index.mdx:6` against `index.mdx:54-56`); the meta description (`astro.config.mjs:17`) is the third. Everything else is a follow-up: unmeasured button contrast, unpinned prose facts, and repeated requirement text. All three headline items are still live at `e5a2ec19`.
