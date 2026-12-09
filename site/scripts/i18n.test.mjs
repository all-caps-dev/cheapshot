// JavaScript. Pins site/i18n.mjs behaviour on the current tree: locale status,
// the English-only config shape, label lookups, and the I18N_PREVIEW CI guard.
// Only node: built-ins; run with `node --test site/scripts/i18n.test.mjs`.

import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, readdirSync } from 'node:fs';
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
const MOD_URL = new URL('../i18n.mjs', import.meta.url).href;

// The ENABLED and docsPattern cases pin the no-language-enabled tree, which I18N_PREVIEW=1 in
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

// The first English page with no .md or .mdx at the same path under docs/<key>/.
function firstMissing(key, pages) {
  const has = (p) => ['.md', '.mdx'].some((ext) => existsSync(join(DOCS_DIR, key, p + ext)));
  return pages.find((p) => !has(p));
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

test('localeStatus: es, ar, zh are not complete, docs.total matches the English tree, reason names the first missing page', () => {
  const pages = englishDocs();
  assert.ok(pages.length > 0, 'expected English docs to be present');
  for (const key of ['es', 'ar', 'zh']) {
    const st = localeStatus(key);
    assert.equal(st.complete, false, `${key} should be incomplete on the current tree`);
    assert.equal(st.docs.total, pages.length, `${key}: docs.total must equal the counted English pages`);
    // The first missing page is found here from the files, not read back from st.docs.missing.
    const first = firstMissing(key, pages);
    assert.ok(first, `${key}: expected a missing page on the current tree`);
    assert.ok(
      st.reason.includes(`first: src/content/docs/${key}/${first}.md`),
      `${key}: reason should name ${first}, got "${st.reason}"`
    );
  }
});

test('with no language enabled, ENABLED is empty and starlightLocaleConfig() is {}', NO_PREVIEW, () => {
  assert.deepEqual(ENABLED, []);
  assert.deepEqual(starlightLocaleConfig(), {});
});

test('docsPattern() has one "!<key>/**" exclusion per locale', NO_PREVIEW, () => {
  const pats = docsPattern();
  const keys = Object.keys(LOCALES);
  assert.equal(pats.length, 1 + keys.length);
  for (const key of keys) assert.ok(pats.includes(`!${key}/**`), `expected !${key}/**`);
  // The base glob matches Starlight's docsLoader set of markdown extensions.
  assert.match(pats[0], /\{markdown,mdown,mkdn,mkd,mdwn,md,mdx\}/);
});

test('en() throws for an unknown key; label() returns the English label', () => {
  assert.throws(() => en('__no_such_key__'), /no key "__no_such_key__"/);
  const key = Object.keys(EN)[0];
  assert.equal(label(key).label, EN[key]);
  assert.deepEqual(label(key).translations, {});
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
