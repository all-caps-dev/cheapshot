# Site i18n inventory

Read-only inventory of the site's locale configuration, UI string files and the `i18n:status` script, built against origin/main `a63fa96d` and rechecked against the current tree, origin/main `e5a2ec19`, where no file under `site/` and no line of `scripts/check-site.sh` changed. Nothing here changes a file other than this report.

The site is Astro + Starlight under `site/`. One module, `site/i18n.mjs`, decides which languages publish; the Astro config, the content config and the status script all read from it (`site/i18n.mjs:18-19`). Today three languages are configured and none is complete, so the site builds English only.

## Summary

- **Configured locales:** three non-English languages in `site/i18n.mjs:39-43`: `es` (`Español`, tag `es`), `ar` (`العربية`, tag `ar`, `dir: 'rtl'`) and `zh` (`简体中文`, tag `zh-Hans`). English is the root locale at `site/i18n.mjs:46`.
- **Published today:** none of the three. `ENABLED` only lists a locale when `localeStatus(key).complete` is true, or under `I18N_PREVIEW=1` (`site/i18n.mjs:169`). All three report 0 of 16 pages and 0 of 21 UI strings, so the build is monolingual English (`site/astro.config.mjs:28`, `site/i18n.mjs:180-189`).
- **What is missing for every locale:** no translated content folder (`site/src/content/docs/<locale>/` does not exist for `es`, `ar` or `zh`) and no UI string file (`site/src/i18n/ui/<locale>.json` does not exist; only `en.json` is present).
- **English source size:** 16 pages under `site/src/content/docs/` and 21 keys in `site/src/i18n/ui/en.json`. Those two counts are the full completeness bar a locale must clear.
- **Built-in Starlight strings:** the only file under `site/src/content/i18n/` is `zh-Hans.json` (31 keys). It is a copy of Starlight's built-in `zh-CN` strings, loaded only when Chinese is on or in preview (`site/src/content.config.ts:19-24`, `i18n` collection).
- **The status script:** `npm run i18n:status` (`site/package.json:12`) runs `site/scripts/i18n-status.mjs`, which reports one line per locale and has a `--disabled` mode (`site/scripts/i18n-status.mjs:12-15`).
- **Preview guard:** `I18N_PREVIEW=1` turns every language on with fallback pages and throws if it is set in CI, so a preview build can never deploy (`site/i18n.mjs:146-166`).

## Locales

One row per configured locale. A locale's content path is the same relative path as each English page, under its folder, with a `.md` or `.mdx` extension; none of the folders exist yet. The UI path is the site's own string file; none exist yet.

| Locale | BCP-47 tag | Content path (expected) | UI strings path (expected) | Built-in Starlight strings | Published? |
|---|---|---|---|---|---|
| `es` | `es` | `site/src/content/docs/es/<same path as each English page>.md` (folder absent) | `site/src/i18n/ui/es.json` (absent) | none (Starlight built-in `es` strings) | No: 0/16 pages, 0/21 UI strings |
| `ar` | `ar` (RTL) | `site/src/content/docs/ar/<same path as each English page>.md` (folder absent) | `site/src/i18n/ui/ar.json` (absent) | none (Starlight built-in `ar` strings) | No: 0/16 pages, 0/21 UI strings |
| `zh` | `zh-Hans` | `site/src/content/docs/zh/<same path as each English page>.md` (folder absent) | `site/src/i18n/ui/zh.json` (absent) | `site/src/content/i18n/zh-Hans.json` (present, 31 keys) | No: 0/16 pages, 0/21 UI strings |
| `en` (root) | `en` | `site/src/content/docs/<path>.md` or `.mdx` (16 pages present) | `site/src/i18n/ui/en.json` (present, 21 keys) | none needed | Yes: root locale, always built |

The 16 English pages are `claude-code.md`, `credits.md`, `docling.md`, `index.mdx`, `install.md`, `introduction.mdx`, `ledger.md`, `mcp.md`, `pdf.md`, `redaction.md`, `research/no-llm.md`, `research/pdf-pipeline.md`, `research/structured-output.md`, `research/video-frames.md`, `use.md` and `video.md` under `site/src/content/docs/`.

## How completeness is decided

`localeStatus(key)` in `site/i18n.mjs:103-139` is the single decision, and `ENABLED` (`site/i18n.mjs:169`) filters `LOCALES` through it. A locale is complete only when all three of these hold (`site/i18n.mjs:113`):

1. `english.length > 0`: there is at least one English page to translate.
2. `missingDocs.length === 0`: every English page under `site/src/content/docs/` has a file at the same relative path under `site/src/content/docs/<locale>/`, with a `.md` or `.mdx` extension (`site/i18n.mjs:54`, `site/i18n.mjs:104-106`). Files whose names start with `_` are skipped, as Starlight's loader skips them (`site/i18n.mjs:74`).
3. `missingUi.length === 0`: every key in `site/src/i18n/ui/en.json` has a non-empty string in `site/src/i18n/ui/<locale>.json` (`site/i18n.mjs:97`, `site/i18n.mjs:108-111`). An empty or whitespace-only value counts as untranslated, so a file with blanks does not switch a locale on.

When a locale is not complete it is left out of the Starlight config entirely (`site/i18n.mjs:180-189`), its folder is excluded from the docs glob so half-translated pages cannot leak out as English pages (`site/i18n.mjs:244-248`), and no picker, `/es/` pages or hreflang are emitted (`site/i18n.mjs:10-12`).

`I18N_PREVIEW=1` overrides the gate for review builds only (`site/i18n.mjs:146-166`); it throws when `CI` or `GITHUB_ACTIONS` is set, and warns once that the build is not deployable. The `i18n-status` script prints `disabled`, `enabled` or `preview` per locale and the reason string from `localeStatus` (`site/scripts/i18n-status.mjs:19-27`).

The `zh-Hans` tag is deliberate: Starlight 0.42 cannot map `zh-Hans` to its built-in Chinese UI strings, so `site/src/content/i18n/zh-Hans.json` supplies them, and the `i18n` collection loads it (`site/src/content.config.ts:24`; `site/i18n.mjs:34-37`).

## Follow-ups

Advisory only; no file other than this report was changed.

1. **`--disabled` has no caller.** `site/scripts/i18n-status.mjs:7` says the flag exists "for scripts/check-site.sh to skip", but `scripts/check-site.sh` never calls `node scripts/i18n-status.mjs` (`scripts/check-site.sh` has no `i18n` reference at all). No test or CI step runs `i18n-status.mjs` or `localeStatus` either (only `site/` itself references them), so the completeness gate is exercised only by the build. Either wire the flag into the site check (see item 2) or correct the comment.
2. **`scripts/check-site.sh` would fail on a half-translated locale folder.** Its per-page loop (`scripts/check-site.sh:13-16`) walks every `.md` and `.mdx` under `src/content/docs`, locale folders included, and requires each to have built. A locale that is off has its folder excluded from the docs glob (`site/i18n.mjs:244-248`), so the first partial `es/` folder makes the site check fail with "page es/... did not build". This is the case the `--disabled` flag was written for (item 1). Latent today because no locale folder exists. (The loop already maps a locale index correctly: its `s|/index$||` turns `es/index` into `es`, expected at `dist/es/index.html`.)
3. **`zh-Hans.json` still carries one English string.** `heading.anchorLabel` is `"Section titled “{{title}}”"` (`site/src/content/i18n/zh-Hans.json:32`), so even when Chinese turns on, that built-in label stays English. Whether this mirrors Starlight's own `zh-CN` file was not checked (no `node_modules` in the review tree). It also needs refreshing whenever Starlight's built-in string set changes, since it is a hand-copied snapshot.
4. **No locale UI file exists at all.** All three locales report `no src/i18n/ui/<locale>.json` from `site/i18n.mjs:124-127`, so a translator starting from the current tree has to create the file and fill all 21 keys, not just edit one.
5. **The completeness bar is 16 pages plus 21 UI strings per locale.** That is the number to size a translation effort against; the bar moves if an English page is added or a UI key is added to `en.json`.
6. **Preview builds are review-only by design.** `I18N_PREVIEW=1` must stay unset in CI (`site/i18n.mjs:147-152`); the Pages workflow does not set it, so a real deploy never publishes fallback pages.
