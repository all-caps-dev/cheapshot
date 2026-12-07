# Advisory review: six small site and docs PRs (#10, #11, #12, #14, #24, #70)

Reviewed commits:

- `2d1dcba80b2cfc542c35317415e66bf31d8a7a81`, "site: landing page content capped at --content-max-width and centred; doc pages unchanged (#10)", 2026-11-02.
- `bff1aa24f01ceac0a72dabd19e5bce49b71fb759`, "site: hero title leads with secrets redacted before upload (#11)", 2026-11-03.
- `24c3891a50e6fe9b05fa0556892d6957e10c198d`, "docs: mark the release runbook as shipped for v0.5.0 (#12)", 2026-11-03.
- `7be973a2f4e311009b1737c0a5a671771493acb2`, "site: add Plausible analytics to the docs (#14)", 2026-11-06.
- `856295b33b7fa7ad5672a14c025dc319700448d4`, "CHG-060: overnight Spark build (GLM-5.3-Flash-1104) (#24)", 2026-11-27.
- `f8f292801d41d33b8bc49f458d46301f91a6ac35`, "release: date 0.6.5 (#70)", 2026-11-28.

Scope: advisory only. This is not a pre-push-review and it ships nothing. It is a static read of each commit's diff and post-image, plus the tagged trees and the current tree at origin/main `e5a2ec19` (the build was written against `a63fa96d`; the three commits since touch none of the cited files except `CHANGELOG.md`, which this doc cites only at the reviewed commits and tags). No source file was changed. The site build was not run: this worktree has no `site/node_modules`, so the CSS and DOM claims are read from the theme source in the main checkout's installed copy (`@astrojs/starlight` 0.42.0 and `lucode-starlight` 1.0.0, the versions pinned in `site/package-lock.json`) and from the comments in the commit. No network was used, so the token expiry in #12 and the analytics host in #14 were not re-checked against the live services. Line numbers are post-image lines from `git show <sha>:<path>` unless a line says otherwise. None of the six commits touches redaction or masking code, so the "never hide less than main" rule is satisfied by construction.

## PR #10

Diff: one file, `site/src/styles/custom.css`, 10 insertions and 3 deletions. It replaces the global `.markdown-wrapper { max-width: none; }` with `.container-main .markdown-wrapper { max-width: none; }` and adds `[data-has-hero] .markdown-wrapper, [data-has-hero] .hero { max-width: var(--content-max-width); margin-inline: auto; }` (`site/src/styles/custom.css:15-26`; the old rule is at pre-image `:15-19`). The commit message says the landing page is capped and centred and doc pages are unchanged.

What holds:

- Starlight sets `data-has-hero` on `<html>` when the page has hero frontmatter (`@astrojs/starlight` 0.42 `dist/components/Page.astro:44`), so both selectors match a splash page.
- The lucode theme renders `.container-main` only in its TOC branch (`lucode-starlight/components/overrides/TwoColumnContent.astro:5`, `:9`); a splash page has no TOC, so its markdown wrapper is a direct child of `<main>` and the `.container-main` rule does not apply. The landing cap therefore applies, while a doc page keeps the uncapped wrapper inside the capped `.main`. The selector split is correct against the installed theme.
- The theme's hero already sits in a `ContainerSection` with the default `lg` cap of 1024px and a centred wrapper (`lucode-starlight/components/overrides/Hero.astro:47`, `components/custom/ContainerSection.astro:9-15` with the `lg` value of 1024px at `:50-52` applied at `:30-32`, and the centred wrapper at `styles/base.css:76-80`), so the `.hero` half of the new rule is redundant today: 64rem is 1024px, and the hero is already capped and centred. The effective change is the wrapper half.

Correctness risks:

1. **The split depends on theme internals.** `data-has-hero` is set whenever a page has hero frontmatter (`Page.astro:44`), not only on splash pages, and the landing rule (`[data-has-hero] .markdown-wrapper`, specificity 0,2,0, at `:22-26`) comes after the doc-page rule (`.container-main .markdown-wrapper`, also 0,2,0, at `:19-21`), so on a doc page with hero frontmatter the selector would match. That has no visible effect today: such a page still renders `.main`, which the theme caps at `--content-max-width` (`TwoColumnContent.astro:44-48`), so a wrapper cap of the same width (64rem at the commit) or a wider one (`--landing-max-width` in the current tree) changes nothing, and no page other than `index.mdx` has hero frontmatter. (Claude review: the build called this a broken "no cap" promise; softened, since the result is the same width.) The doc-versus-landing split relies on the theme rendering `.container-main` only in its TOC branch (`TwoColumnContent.astro:5`, `:9`); a theme upgrade that changes that branch would move the doc wrapper, but the landing cap would still win on source order. No test pins the landing width: `scripts/check-site.sh` builds the site and checks the skip link, page presence, alt text, research and credits drift, and contrast, but not layout. Severity: low; a theme upgrade could change the layout without a red build.
2. **The landing cap is tied to the doc width.** `var(--content-max-width)` is 64rem at the commit (pre-image `:7-9`), so the landing width and the doc width share one variable; a later doc-width change would move the landing cap with it. The current tree already separates them (`site/src/styles/custom.css:9-12`, `--content-max-width: 40rem` and `--landing-max-width: 64rem`, with the landing rule at `:25-29` using the landing variable), so this was corrected after the fact. Severity: low.
3. **A doc page with `tableOfContents: false` would have no `.container-main`.** In that case the wrapper would have no max-width rule at all and would run the width of `<main>`. This is the theme's own behaviour (its `.markdown-wrapper` sets no width, `MarkdownContent.astro:11-16`) and was the same before #10, whose old global rule was also `max-width: none`; #10 neither causes nor fixes it. No page sets `tableOfContents` today (no match in `site/src/content/docs`), so this is latent. Severity: low.
4. **The `.hero` cap is redundant with the theme's `lg` section cap.** If the hero layout ever moves to `xl` (1280px), the 1024px cap would bind and the hero would be narrower than its section. Intentional or not, it is worth a comment. Severity: nit.

Test gaps: no automated width check; a visual regression from a theme upgrade would pass CI. The site check's contrast gate is unrelated.

Verdict: sound for its purpose, with a theme-coupling fragility and no layout test.

## PR #11

Diff: one line in `site/src/content/docs/index.mdx:6`. The hero title changes from "Cheapshot: give your agent the words, not the pixels" to "Cheapshot: your agent reads the screen, and secrets never reach the API" (old title at pre-image `:6`). Nothing else changes.

What holds: the new title is benefit-led and keeps the product name; the frontmatter `title: Cheapshot` (line 2) and the `description` (line 3, which carries OCR and redaction) are unchanged, so the page title and meta description are unchanged; the tagline (line 7) still explains what the product does; no layout or accessibility change.

Correctness risks:

1. **"secrets never reach the API" is an absolute claim, and the same commit's tree says redaction is best-effort.** `site/src/content/docs/redaction.md:82-84` at `bff1aa24` says "Redaction is best-effort on OCR output, not a guarantee. Do not point this at something whose secrets must never leak", and the current tree keeps the same wording at `:226`. A secret the rules miss, such as an OCR-garbled key or an unknown format, does reach the API, so the H1 overclaims. Severity: medium for a landing page whose pitch is trust. Suggested wording: "secrets are redacted before they reach the API", or "the secrets it finds never reach the API".
2. **"the API" narrows the claim to cloud providers.** Cheapshot also feeds local models, where no API is involved. Severity: low.
3. **The title is 71 characters and will wrap to several lines at hero size on a phone.** No test pins the hero copy or its length. Severity: low.
4. **Later commits changed the title again.** The current `site/src/content/docs/index.mdx:6` reads "Keep your secrets safe! Let any LLM read your screenshots and PDFs, vision or not", so #11's copy was superseded; the review judges the PR as merged. Note only.

Verdict: sound as a copy change, with one overclaim to soften.

## PR #12

Diff: `docs/release.md`, 11 insertions and no deletions. It adds a status section at `:5-12` recording that v0.5.0 shipped on 2026-11-04, tagged at `bff1aa2`, with the tap formula pointing at v0.5.0, a `COMMITTER_TOKEN` expiry of 2027-04-01, and a 403 fix for the tap job. It also adds a "Superseded" note at `:92` for the unsigned tap path.

What holds:

- The status matches the tag: v0.5.0 is at `bff1aa24`, whose creatordate is 2026-11-03 19:29 -0500, or 2026-11-04 00:29 UTC, so "shipped 2026-11-04" and "tagged at `bff1aa2`" are correct.
- The "Superseded" note is clear and keeps the unsigned path as a documented fallback.
- The status sits before the steps, so a reader sees it first.

Correctness risks:

1. **The file is still a v0.5.0-specific runbook.** The title at the commit is "Release runbook: v0.5.0" (`:1`). The status, placed first, does label the file "the record of how v0.5.0 went out" and says "the steps below stay as written" (`:7`), but the imperative steps below it carry no per-step marker: `:16` says "main is ahead of origin/main by the Phase 1 and Phase 2 commits, unpushed", which is false after the v0.5.0 push, and `:23` still says `git push origin main`. A future releaser could follow them as if they were next. The current tree generalizes the title to "Release runbook", adds v0.6.0 and v0.6.5 status sections (`docs/release.md:1`, `:14-25`) and a "Binary release order" section (`:27`), so the title is fixed later; the v0.5.0 steps themselves still follow unmarked in the current tree (`docs/release.md:42`, `:44`, `:51`), after the current "Binary release order". Severity: low, since `:7` already labels them as a record (Claude review: softened from medium-low).
2. **The line `:3` "Nothing in this repo pushes, tags, or creates remote things on its own" reads oddly next to the status's own tap bullet.** The tap job wrote the formula (`:10`), and the release workflow creates the GitHub release. Both run only after a human pushes a tag, so "on its own" holds literally and this is not a contradiction (Claude review: softened); a clause naming them would still help. Suggested wording: "the steps below are hand steps; the release workflow and tap job run after the tag". Severity: nit.
3. **The token expiry is a fact no check in the repo verifies.** If the token expires, the tap job fails; the status warns the reader, which is the right handling. Severity: low.
4. **The 403 troubleshooting note sits inside a status section.** It is useful, but it belongs under a troubleshooting heading. Severity: nit.

Test gaps: docs-only. No check compares the status date to the tag; the current runbook already says "Nothing checks this date against the tag" for the changelog (`:29`), so the same manual gap applies here.

Verdict: accurate and useful as a record; the historical steps and the line-3 claim need labeling.

## PR #14

Diff: `site/astro.config.mjs:19-23`, 5 insertions and no deletions. It adds a Starlight `head` array with a deferred external Plausible script from `https://stats.ilano.fyi/js/pa-Q8k7ajw1geZTJC-_LaKW6.js` and an inline bootstrap that defines `window.plausible`, `plausible.init`, and calls `plausible.init()`.

What holds:

- The script ID is a public site key, not a secret.
- The inline bootstrap runs during parsing and defines the queue stub; the deferred external script runs after parsing, so the queue is drained. This is the standard Plausible pattern. Plausible's own snippet uses `async`; `defer` is safe here because the stub runs first.
- The absolute URL is unaffected by the site's `/cheapshot/` base.

Not verified: the code comment says the script is self-hosted at stats.ilano.fyi and sets no cookies (`site/astro.config.mjs:19`), and cookieless is how Plausible is designed, but no network was used for this review (Scope), so neither the host nor the served script was checked. The external script tag has no `integrity` attribute (`site/astro.config.mjs:20`), so whatever stats.ilano.fyi serves runs on every page, and a change there needs no repo diff.

Correctness risks:

1. **The analytics request has no visible privacy note.** The only statement is the code comment at `:19`. The docs' privacy claims are about OCR text, not pageviews, so this is not a contradiction, but a reader of the site has no visible statement that pageviews go to stats.ilano.fyi. Severity: low; add a line to the docs or a privacy note.
2. **No CSP exists today.** If one is added later, `script-src` must allow stats.ilano.fyi and the inline bootstrap (`'unsafe-inline'` or a hash or nonce). Severity: low; note for the future.
3. **The site check does not assert the analytics tags are present.** `scripts/check-site.sh` builds the site and checks the skip link, page presence, alt text, research and credits drift, and contrast, but not the analytics tags. A later config edit could drop the analytics silently. Severity: low; add `grep -q 'stats.ilano.fyi' dist/index.html`.
4. **If stats.ilano.fyi is unreachable, the deferred script fails silently.** The page still loads. Expected. Severity: nit.

Verdict: sound; add a visible privacy note and a build assertion.

## PR #24

Diff: one line in `CHANGELOG.md:12`. The heading changes from "## 0.6.0 (unreleased)" to "## 0.6.0 (2026-11-26)".

What holds:

- The date is the tag's UTC date: v0.6.0 is at `1c0876ab`, creatordate 2026-11-25 23:08:35 -0500, or 2026-11-26 04:08 UTC; the changelog says dates are UTC (`:3`). Correct.
- The section's claim "Ships with cheapshot-mcp 0.1.3 and plugin 0.1.1" checks out at the tag: `git show v0.6.0:plugin/.claude-plugin/plugin.json` gives version 0.1.1, and the `mcp-v0.1.3` tag exists.

Correctness risks:

1. **The tag was created before this PR, so the released tree still says unreleased.** `git show v0.6.0:CHANGELOG.md:5` is "## 0.6.0 (unreleased)", and `git merge-base --is-ancestor v0.6.0 856295b3` confirms #24 is after the tag. The PR is a post-release backfill: the tagged artifact's changelog says unreleased, and the fix lands on main afterward. The current runbook's "Binary release order" says to date the changelog before tagging (`docs/release.md:29`), which would prevent this; that section was added later. Severity: low to medium for documentation accuracy at the tag.
2. **The commit subject describes the release's origin, not the diff.** "CHG-060: overnight Spark build (GLM-5.3-Flash-1104) (#24)" makes a `git log` reader expect a Spark build; the body says "0.6.0 heading marked released". Suggested subject: "CHANGELOG: mark 0.6.0 released (2026-11-26)". Severity: low.
3. **No check ties the changelog date to the tag.** The current runbook says so (`docs/release.md:29`), so the date is manual. A check in the release workflow could compare the heading date to the tag's UTC date. Severity: low.

Test gaps: no automated date check; the tag tree proves the ordering problem.

Verdict: correct content, late; the ordering is the issue.

## PR #70

Diff: one line in `CHANGELOG.md:5`. The heading changes from "## 0.6.5 (unreleased)" to "## 0.6.5 (2026-11-29)".

What holds:

- The date is the tag's UTC date: v0.6.5 is at `f8f29280`, the commit of this PR, with creatordate 2026-11-28 23:29:20 -0500, or 2026-11-29 04:29 UTC; the tag tree has the dated heading (`git show v0.6.5:CHANGELOG.md:5`). Unlike #24, the tag includes the change.
- The tag was created 5 seconds after the commit (23:29:15 versus 23:29:20), so the release workflow ran on the dated tree.
- The section's "prepared as 0.6.1 and ships as 0.6.5; there is no 0.6.1 release" checks out: the tag list has no v0.6.1.

Correctness risks:

1. **The plugin and MCP timing is stated, if densely.** The section says the later hook and skill changes "reach plugin users with plugin 0.1.4, released after the binary together with cheapshot-mcp 0.1.4", then "Until then a cached plugin 0.1.3 can keep an older hook" (`CHANGELOG.md:7` at the commit); at the v0.6.5 tag, `plugin/.claude-plugin/plugin.json` and `mcp/package.json` are both 0.1.3, which matches that wording, and the current `docs/release.md:25` confirms 0.1.4 went out after the binary. A shorter sentence ("this tag ships plugin 0.1.3; 0.1.4 comes later") would read faster, but nothing is wrong. Severity: nit (Claude review: softened from low to medium, since "Until then" already makes the timing explicit).
2. **The heading date is UTC, so a New York reader sees the release dated the next day.** The tag was 23:29 EST on 2026-11-28; the changelog's "Dates are UTC" line (`:3`) explains it, and the current `docs/release.md:19` also says 2026-11-29. Note only.
3. **The section's PR range ends at #69.** `CHANGELOG.md:7` at the commit says "PRs [#21] to [#69]", while the tagged commit is #70 and the release includes it. This predates the date change and was already flagged in the review of PR #71; it is recorded here because it is visible in the #70 tree. Severity: low.
4. **No check ties the date to the tag.** Same as #24; for #70 the manual order worked. Severity: low.

Verdict: correct and correctly ordered; the stale PR range is the only open item, and it is already recorded.

## Follow-ups

1. **#10:** keep the landing and doc widths in separate variables (the current tree already does), add a comment naming the theme's `TwoColumnContent` TOC branch and Starlight's `data-has-hero`, and add a site-check assertion for the landing cap, or a visual check, so a theme upgrade cannot silently uncap the landing page.
2. **#11:** soften the hero title to match the docs' best-effort wording in `site/src/content/docs/redaction.md`. Avoid "never" unless the rule set is complete. The current title (`site/src/content/docs/index.mdx:6` at `e5a2ec19`, "Keep your secrets safe!") drops "never" but still promises more than the caution at `:54-56`; that live item is `review-PR-13.md` risk 2 and follow-up 8. The #11 wording is what this review records.
3. **#12:** the current tree generalizes the runbook title (`docs/release.md:1`) and adds the current "Binary release order" (`:27`); optionally mark the v0.5.0 steps from `:42` on as historical, add a clause to line 3 naming the release workflow and the tap job, move the 403 troubleshooting out of the status section, and optionally add a status-date-versus-tag check.
4. **#14:** add a visible privacy note for analytics (pageviews go to stats.ilano.fyi; say cookieless once the served script is confirmed to set none), add a site-check assertion for the analytics tags, and note the CSP requirement if a CSP is added later.
5. **#24 and #70:** add a changelog-date-versus-tag check in the release workflow, or keep the manual rule and say so. For #24, the tag tree still says unreleased, so the check would have caught it; for #70, the manual order worked.
6. **Test gaps across the set:** no automated landing-width check, no analytics-tag check, no changelog-date check and no release-status-date check. None blocks the site or a release, but each is a silent-regression path.
