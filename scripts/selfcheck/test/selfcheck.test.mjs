// JavaScript (Node 22.18+). Tests for scripts/selfcheck/selfcheck.mjs: a current install passes,
// and a stale one fails with the command that fixes it. Run: node --test scripts/selfcheck/test/*.test.mjs
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { claudePluginRows } from '../selfcheck.mjs';

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../..');

// A fake Claude home whose installed_plugins.json points at a copy of the repo's paste plugin.
function fakeHome() {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'selfcheck-test-'));
  const install = path.join(home, 'plugins/cache/all-caps-dev/cheapturn-paste/x');
  fs.cpSync(path.join(repo, 'paste-plugin'), install, { recursive: true });
  const version = JSON.parse(fs.readFileSync(path.join(install, '.claude-plugin/plugin.json'), 'utf8')).version;
  fs.writeFileSync(path.join(home, 'plugins/installed_plugins.json'), JSON.stringify({
    version: 2, plugins: { 'cheapturn-paste@all-caps-dev': [{ scope: 'user', installPath: install, version }] } }));
  return { home, install };
}

test('an install that matches the checkout passes', () => {
  const { home } = fakeHome();
  const rows = claudePluginRows(repo, [home]).filter(r => r.check.includes('cheapturn-paste'));
  assert.equal(rows.length, 1);
  assert.equal(rows[0].status, 'PASS');
  fs.rmSync(home, { recursive: true, force: true });
});

test('a stale install fails and names the update command', () => {
  const { home, install } = fakeHome();
  const hook = fs.readdirSync(path.join(install, 'hooks'))[0];
  fs.appendFileSync(path.join(install, 'hooks', hook), '\n// stale\n');
  const [r] = claudePluginRows(repo, [home]).filter(x => x.check.includes('cheapturn-paste'));
  assert.equal(r.status, 'FAIL');
  assert.match(r.detail, new RegExp(`differs hooks/${hook}`));
  assert.match(r.fix, /claude plugin update cheapturn-paste@all-caps-dev/);
  fs.rmSync(home, { recursive: true, force: true });
});

test('a plugin under its old id fails and names the swap', () => {
  const { home } = fakeHome();
  const file = path.join(home, 'plugins/installed_plugins.json');
  fs.writeFileSync(file, fs.readFileSync(file, 'utf8').replace('cheapturn-paste@', 'cheapshot-paste@'));
  const [r] = claudePluginRows(repo, [home]).filter(x => x.check.includes('cheapshot-paste'));
  assert.equal(r.status, 'FAIL');
  assert.match(r.fix, /plugin uninstall cheapshot-paste@all-caps-dev; .*plugin install cheapturn-paste@all-caps-dev/);
  fs.rmSync(home, { recursive: true, force: true });
});
