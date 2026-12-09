// JavaScript. Pins site/i18n.mjs behaviour against the files on the tree: locale status,
// the config shape that follows it, label lookups, and the I18N_PREVIEW CI guard.
// Only node: built-ins; run with `node --test site/scripts/i18n.test.mjs`.

import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join, relative, sep } from 'node:path';

import {
  EN,
  ENABLED,
  LOCALES,
  PREVIEW,
  docsPattern,
  en,
  label,
  localeStatus,
  starlightLocaleConfig,
} from '../i18n.mjs';

const SITE_DIR = fileURLToPath(new URL('..', import.meta.url));
const DOCS_DIR = join(SITE_DIR, 'src', 'content', 'docs');
const UI_DIR = join(SITE_DIR, 'src', 'i18n', 'ui');
const MOD_URL = new URL('../i18n.mjs', import.meta.url).href;

// The ENABLED and docsPattern cases pin the non-preview rule (only complete locales), which I18N_PREVIEW=1 in
// the parent env turns off at import; skip them then instead of failing.
const NO_PREVIEW = { skip: PREVIEW ? 'I18N_PREVIEW=1 enables every locale' : false };

// The English pages, worked out here and not by i18n.mjs: .md/.mdx files, "_"
// files skipped, locale folders skipped, as sorted "research/no-llm" paths with
// no extension. Counted here so the tests never hard-code 16.
function englishDocs() {
  const skip = new Set(Object.keys(LOCALES));
  const found = [];
  const walk = (dir) => {
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      if (entry.isDirectory()) {
        if (dir === DOCS_DIR && skip.has(entry.name)) continue;
        walk(join(dir, entry.name));
      } else if (!entry.name.startsWith('_') && /\.(?:md|mdx)$/.test(entry.name)) {
        found.push(relative(DOCS_DIR, join(dir, entry.name)).replace(/\.mdx?$/, '').split(sep).join('/'));
      }
    }
  };
  walk(DOCS_DIR);
  return found.sort();
}

// Fresh node process importing i18n.mjs, so the module-level PREVIEW/ENABLED
// computation runs under the case's exact env. CI and GITHUB_ACTIONS are
// dropped from a copy of the parent env unless the case sets them.
function importInChild(vars = {}) {
  const env = { ...process.env };
  delete env.CI;
  delete env.GITHUB_ACTIONS;
  delete env.I18N_PREVIEW;
  Object.assign(env, vars);
  return spawnSync(
    process.execPath,
    // --input-type=module keeps the top-level await in the -e snippet valid.
    ['--input-type=module', '-e', `await import(${JSON.stringify(MOD_URL)});`],
    { env, encoding: 'utf8' }
  );
}

// What this test expects for one locale, worked out from the files here and not
// by i18n.mjs: the English pages with no translation, and the English UI keys
// that src/i18n/ui/<key>.json leaves out or blank. Complete means both are empty,
// so the test follows the tree when a translation lands instead of pinning "incomplete".
function expectedStatus(key, pages) {
  const has = (p) => ['.md', '.mdx'].some((ext) => existsSync(join(DOCS_DIR, key, p + ext)));
  const missingDocs = pages.filter((p) => !has(p));
  const uiFile = join(UI_DIR, `${key}.json`);
  const ui = existsSync(uiFile) ? JSON.parse(readFileSync(uiFile, 'utf8')) : {};
  const missingUi = Object.keys(EN).filter((k) => typeof ui[k] !== 'string' || ui[k].trim() === '');
  return { missingDocs, missingUi, complete: pages.length > 0 && missingDocs.length === 0 && missingUi.length === 0 };
}

test('localeStatus: complete matches the counted pages and UI strings, docs.total matches the English tree, reason names the first missing page', () => {
  const pages = englishDocs();
  assert.ok(pages.length > 0, 'expected English docs to be present');
  for (const key of Object.keys(LOCALES)) {
    const st = localeStatus(key);
    const want = expectedStatus(key, pages);
    assert.equal(st.complete, want.complete, `${key}: complete should be ${want.complete}`);
    assert.equal(st.docs.total, pages.length, `${key}: docs.total must equal the counted English pages`);
    assert.deepEqual(st.docs.missing, want.missingDocs, `${key}: docs.missing`);
    assert.deepEqual(st.ui.missing, want.missingUi, `${key}: ui.missing`);
    if (want.missingDocs.length) {
      assert.ok(
        st.reason.includes(`first: src/content/docs/${key}/${want.missingDocs[0]}.md`),
        `${key}: reason should name ${want.missingDocs[0]}, got "${st.reason}"`
      );
    }
  }
});

test('without preview, ENABLED is exactly the complete locales and starlightLocaleConfig() follows it', NO_PREVIEW, () => {
  const pages = englishDocs();
  const want = Object.keys(LOCALES).filter((key) => expectedStatus(key, pages).complete);
  assert.deepEqual(ENABLED, want);
  const cfg = starlightLocaleConfig();
  if (want.length === 0) {
    assert.deepEqual(cfg, {});
  } else {
    assert.equal(cfg.defaultLocale, 'root');
    assert.deepEqual(Object.keys(cfg.locales), ['root', ...want]);
  }
});

test('docsPattern() has one "!<key>/**" exclusion per locale that is off', NO_PREVIEW, () => {
  const pats = docsPattern();
  const off = Object.keys(LOCALES).filter((key) => !ENABLED.includes(key));
  assert.equal(pats.length, 1 + off.length);
  for (const key of off) assert.ok(pats.includes(`!${key}/**`), `expected !${key}/**`);
  // The base glob matches Starlight's docsLoader set of markdown extensions.
  assert.match(pats[0], /\{markdown,mdown,mkdn,mkd,mdwn,md,mdx\}/);
});

test('en() throws for an unknown key; label() returns the English label', () => {
  assert.throws(() => en('__no_such_key__'), /no key "__no_such_key__"/);
  const key = Object.keys(EN)[0];
  assert.equal(label(key).label, EN[key]);
  // translations come from ENABLED locales, which I18N_PREVIEW=1 turns on, so only pin {} without it.
  if (!PREVIEW) assert.deepEqual(label(key).translations, {});
});

test('child: I18N_PREVIEW=1 with CI=1 exits non-zero and stderr names the guard', () => {
  const res = importInChild({ I18N_PREVIEW: '1', CI: '1' });
  assert.notEqual(res.status, 0);
  assert.ok(res.stderr.includes('I18N_PREVIEW=1 is set in CI'), `stderr was: ${res.stderr}`);
});

test('child: I18N_PREVIEW unset exits 0', () => {
  const res = importInChild();
  assert.equal(res.status, 0, `stderr was: ${res.stderr}`);
});

test('child: I18N_PREVIEW=1 with GITHUB_ACTIONS set (no CI) also trips the guard', () => {
  const res = importInChild({ I18N_PREVIEW: '1', GITHUB_ACTIONS: 'true' });
  assert.notEqual(res.status, 0);
  assert.ok(res.stderr.includes('I18N_PREVIEW=1 is set in CI'), `stderr was: ${res.stderr}`);
});

test('child: CI alone, or I18N_PREVIEW=1 alone, exits 0', () => {
  const ci = importInChild({ CI: '1' });
  assert.equal(ci.status, 0, `CI=1 stderr was: ${ci.stderr}`);
  const preview = importInChild({ I18N_PREVIEW: '1' });
  assert.equal(preview.status, 0, `I18N_PREVIEW=1 stderr was: ${preview.stderr}`);
  // Outside CI a preview import only warns that the build is not deployable.
  assert.ok(preview.stderr.includes('NOT DEPLOYABLE'), `I18N_PREVIEW=1 stderr was: ${preview.stderr}`);
});
