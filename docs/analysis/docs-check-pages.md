# Docs check: pages.yml and check-site.sh against the site folder

Advisory, read-only check of `.github/workflows/pages.yml` and `scripts/check-site.sh` against the `site/` folder they build and test. No workflow, script or site file was changed. Scope: no reviewed commit; every citation is checked against the current tree origin/main e5a2ec19 (review pass, 2026-12-07). The build ran on f9e4fb7c; none of the cited workflow, script, site or docs files changed between the two.

## Summary

The Pages workflow and the site check agree on the site folder in the places that matter today: the build path, Node version, lockfile, Astro origin and base, the page set, the nojekyll marker, the three research drift copies, the credits drift copy, the 1,018 figure and the contrast baseline all resolve to real files in `site/` or `docs/`. Two real gaps stand out. The workflow's push filter does not include `docs/credits.md`, which `scripts/check-site.sh` reads, so an edit to that one file does not run the check (`.github/workflows/pages.yml:6-7` against `scripts/check-site.sh:36` and `docs/credits.md:3`). The workflow also has no `pull_request` trigger, so the site check is a post-merge gate only (`.github/workflows/pages.yml:3-8` running `.github/workflows/pages.yml:26`); `ci.yml` does not run it, and only the local sweeps `scripts/check-phase2.sh:8` and `scripts/check-phase3.sh:10` call it. The rest are latent: the page loop in `scripts/check-site.sh:13-16` does not understand the i18n exclusions in `site/src/content.config.ts:11-15` or `site/i18n.mjs:244-248`, and does not skip `_`-prefixed files the way `site/i18n.mjs:58` and `site/i18n.mjs:74` say the loader does. None of those bite today because `site/src/content/docs/` holds only English pages and no underscore files.

## Matches

| Claim | Workflow or script line | Site file compared |
|---|---|---|
| The build job builds the folder the check tests | `.github/workflows/pages.yml:35` sets `path: ./site` | `site/package.json:9` (`"build": "astro build"`) |
| CI and the workflow use Node 22 | `.github/workflows/pages.yml:22` and `.github/workflows/pages.yml:36` set `node-version: 22` | `site/.nvmrc:1` is `22`; `site/package.json:6` requires `>=22.12.0` |
| The npm cache points at an existing lockfile | `.github/workflows/pages.yml:23-24` caches `site/package-lock.json` | `site/package-lock.json:1` exists and names `cheapshot-docs` at `site/package-lock.json:2` |
| The check job runs the site script | `.github/workflows/pages.yml:26` runs `CI=1 bash scripts/check-site.sh` | `scripts/check-site.sh:1-2` is a POSIX sh script with `set -e` |
| The script requires a package.json | `scripts/check-site.sh:4` tests `site/package.json` | `site/package.json:1` exists |
| The script checks the Astro base for GitHub Pages | `scripts/check-site.sh:6` greps `base: '/cheapshot/'` | `site/astro.config.mjs:11` sets `base: '/cheapshot/'` |
| The script checks the Astro origin | `scripts/check-site.sh:7` greps `site: 'https://all-caps-dev.github.io'` | `site/astro.config.mjs:10` sets that origin |
| The script installs from the lockfile and builds | `scripts/check-site.sh:8-9` runs `npm ci` under `CI` and `npm run build` | `site/package.json:9` defines the build script |
| The home page exists to produce `dist/index.html` | `scripts/check-site.sh:10` tests `dist/index.html` | `site/src/content/docs/index.mdx:1-4` is the splash home page |
| The nojekyll marker exists in the public folder | `scripts/check-site.sh:11` tests `dist/.nojekyll` | `site/public/.nojekyll:1` exists as a zero-byte file copied into `dist/` |
| The skip link check targets the use page | `scripts/check-site.sh:12` greps `dist/use/index.html` | `site/src/content/docs/use.md:1-4` is the `use` page |
| The page loop covers the pages that exist | `scripts/check-site.sh:13-16` walks `src/content/docs` for `.md` and `.mdx` | `site/src/content/docs/use.md:1`, `site/src/content/docs/research/no-llm.md:1` and the other 14 pages listed in the folder |
| The alt-text gates pass on current content | `scripts/check-site.sh:18-19` reject empty markdown alt and `<img>` without alt | `site/src/content/docs/video.md:26` carries a non-empty alt; no `<img>` tags exist in `site/src/content/docs/` |
| The three research pages are verbatim copies with matching offsets | `scripts/check-site.sh:23-29` tails the page at line 8 and the source at line 3 and diffs them | `site/src/content/docs/research/video-frames.md:8` matches `docs/research/2026-09-12-video-frames.md:3`; the same holds for `site/src/content/docs/research/structured-output.md:8` and `site/src/content/docs/research/pdf-pipeline.md:8` against their sources |
| The 1,018 figure is present on both required pages | `scripts/check-site.sh:31` greps `1,018` in `index.mdx` and `introduction.mdx` | `site/src/content/docs/index.mdx:29` and `site/src/content/docs/introduction.mdx:34` both carry it |
| The no-llm page exists | `scripts/check-site.sh:32` tests `research/no-llm.md` | `site/src/content/docs/research/no-llm.md:1` exists |
| The credits page is the docs body with matching offsets | `scripts/check-site.sh:35-38` tails the page at line 6 and the source at line 3 and diffs them | `site/src/content/docs/credits.md:6` matches `docs/credits.md:3` |
| The contrast helper is present and executable | `scripts/check-site.sh:43-44` requires `../scripts/contrast-ratio.sh` to be executable | `scripts/contrast-ratio.sh:1` is a `#!/bin/sh` script, mode 755 |
| The recorded baseline matches the values the script reads | `scripts/check-site.sh:56-62` compares built CSS to `# baseline-oklch:` | `docs/site-colors.txt:12` records `light=oklch(14.5% 0 0)/oklch(100% 0 0) dark=oklch(98.5% 0 0)/oklch(14.5% 0 0)` |
| The recorded contrast pairs pass the vendored ratio check | `scripts/check-site.sh:64-66` runs `contrast-ratio.sh` on each pair | `docs/site-colors.txt:7` records `#0a0a0a/#ffffff #fafafa/#0a0a0a` |
| The theme whose CSS the script parses is the declared dependency | `scripts/check-site.sh:48-52` parses `--foreground` and `--background` from `dist/_astro/*.css` | `site/package.json:17` declares `lucode-starlight`; `docs/site-colors.txt:2-5` records that theme's values |
| The deploy job publishes the project site the config describes | `.github/workflows/pages.yml:38-46` deploys with `actions/deploy-pages@v5` under the `github-pages` environment | `site/astro.config.mjs:10-11` sets the Pages origin and repo base |
| The baseline gate is exact on purpose: any theme colour change fails until the file is re-measured, even when the new colours pass AA | `scripts/check-site.sh:55-62` requires equality with the recorded baseline | `docs/site-colors.txt:10-12` records it as "the byte-for-byte record ... a mismatch means re-measure"; a `lucode-starlight` change at `site/package.json:17` needs a re-measure in the same change (follow-up 10) |
| The workflow holds the permissions Pages needs | `.github/workflows/pages.yml:10-13` grants `pages: write` and `id-token: write` | `site/astro.config.mjs:10` targets GitHub Pages |

## Mismatches

| Issue | Workflow or script line | Site file compared |
|---|---|---|
| The push filter omits `docs/credits.md`, so editing that file alone does not run the check or deploy | `.github/workflows/pages.yml:6-7` lists `site/**`, the workflow, `scripts/check-site.sh`, `scripts/contrast-ratio.sh`, `docs/site-colors.txt` and `docs/research/**` only | `scripts/check-site.sh:36` reads `../docs/credits.md`, and `docs/credits.md:3` is the body it compares against `site/src/content/docs/credits.md:6` |
| The site check runs after merge, not on pull requests | `.github/workflows/pages.yml:3-8` triggers only on `push` to `main` and `workflow_dispatch` | `.github/workflows/pages.yml:26` (the only CI caller of `scripts/check-site.sh`; `scripts/check-phase2.sh:8` and `scripts/check-phase3.sh:10` are local sweeps) is therefore never a pre-merge gate for a change under `site/src/content/docs/use.md:1` or any other page |
| The page loop does not apply the i18n exclusions the build applies | `scripts/check-site.sh:13-16` walks every `.md` and `.mdx` under `src/content/docs` | `site/src/content.config.ts:11-15` loads docs through `docsPattern()`, and `site/i18n.mjs:244-248` excludes each switched-off locale folder; a translated folder under `site/src/content/docs/es/` would be skipped by the build but demanded at `dist/es/...` by the script |
| The page loop does not skip underscore files, which the loader skips | `scripts/check-site.sh:13-16` includes every match from `find` | `site/i18n.mjs:58` and `site/i18n.mjs:74` say files starting with `_` are skipped by Starlight's loader, so a `_partial.md` under `site/src/content/docs/` would fail the loop's `dist/...` test |

## Follow-ups

1. Add `docs/credits.md` to the push filter in `.github/workflows/pages.yml:6-7`, because `scripts/check-site.sh:36` reads it and compares it with `site/src/content/docs/credits.md:6`.
2. Add a `pull_request` trigger for `site/**` so the `.github/workflows/pages.yml:26` check gates a site change before merge, not only after a push to `main` (`.github/workflows/pages.yml:3-8`).
3. Teach `scripts/check-site.sh:13-16` the same exclusions as `site/i18n.mjs:244-248` and the underscore skip at `site/i18n.mjs:58`, or have it read the page list from the loader rather than from `find`.
4. Extend the drift loop at `scripts/check-site.sh:23-29` to cover `site/src/content/docs/research/no-llm.md:1`, which has no source under `docs/research/` and is the only research page not diffed.
5. Widen the skip-link check at `scripts/check-site.sh:12` beyond `dist/use/index.html`, or state in the script that one page is the proxy for the theme's skip link.
6. Relax or document the `<img>` alt rule at `scripts/check-site.sh:19`: empty `alt=""` is valid for decorative images, and the rule would fail one today if any were added.
7. Drop the duplicate build: `.github/workflows/pages.yml:26` builds via `scripts/check-site.sh:9` and `.github/workflows/pages.yml:33-36` builds again through `withastro/action@v6`. Sharing the `dist/` artifact would cut one build.
8. Add a `concurrency` group to `.github/workflows/pages.yml:3-8` so two pushes to `main` cannot deploy out of order through `.github/workflows/pages.yml:38-46`.
9. Pin the actions by commit SHA rather than tag at `.github/workflows/pages.yml:19-20`, `.github/workflows/pages.yml:33` and `.github/workflows/pages.yml:46`. `scripts/check-workflows.sh:30-31` greps for the `withastro/action@v6` and `actions/deploy-pages@v5` tags, so it must change in the same PR. The merged `docs/analysis/ci-inventory.md` already carries this repo-wide as its follow-up 1.
10. When `lucode-starlight` is upgraded at `site/package.json:17`, re-measure `docs/site-colors.txt:12` in the same change, since `scripts/check-site.sh:56-62` treats the baseline as exact.
