#!/usr/bin/env node
// JavaScript (Node 22.18+). One-command selfcheck for a Mac that runs cheapshot.
//
// 1. Inventory: compares every installed cheapshot piece with the checkout this script runs from
//    (or --repo): the Claude Code plugins (each Claude home's installed_plugins.json), any
//    --plugin-dir copy a running claude process loads, the Antigravity plugin, the managed Codex
//    guard files, the clones the agy and codex proxies run from, the cheapshot binary (version and
//    the subcommands the plugins call), and the cheapshot-mcp pin against npm. A stale piece is a
//    FAIL with the command that fixes it. The fix is printed, never run.
// 2. Local checks: the paste plugin's tests (`claude plugin test`) and the Claude #pixels hook test
//    against the real binary (plugin/tests/test-pixels.sh).
// 3. Live checks (--live, they send one short prompt each to the real model): codex-proxy with an
//    image, codex-proxy with #pixels, the real codex app-server with no proxy, and agy through its
//    generated launcher. Each sends the synthetic fixture fixtures/aws-key.png (a fake AWS key)
//    and passes only when the key never shows up raw. A line that holds the key is withheld from output.
//
// Prints one PASS/FAIL/WARN/SKIP table. Exit 0 when nothing failed, 1 when anything did, 2 on bad
// usage. WARN (the checkout itself has edits or is off origin/main) does not change the exit code.
// Steps that use Vision run through scripts/vision-lock.sh, so CHEAPSHOT_VISION_LOCK applies.
//
// Paths come from flags or environment variables (see --help); nothing here names a host.
import { execFileSync, spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const HOME = os.homedir();
const MARKET = 'all-caps-dev';
// The binary subcommands the plugins and proxies call. A binary without one of them is stale.
const SUBCOMMANDS = ['mask', 'warm', 'prompt-pixels', 'prompt-originals', 'allow', '--text', '--ledger'];

const USAGE = `usage: node scripts/selfcheck/selfcheck.mjs [--repo <dir>] [--live] [--no-local] [--log-dir <dir>]

  --repo <dir>      the cheapturn checkout to compare against (default: this script's checkout)
  --live            also run the live model checks (Codex and agy; each sends one prompt)
  --no-local        skip the local test runs (paste plugin tests, #pixels hook test)
  --log-dir <dir>   keep each check's masked log there (default: a temp dir, kept on FAIL)

Environment (lists are colon-separated):
  CHEAPSHOT_SELFCHECK_CLAUDE_HOMES   Claude config dirs (default ~/.claude)
  CHEAPSHOT_SELFCHECK_PLUGIN_DIRS    --plugin-dir copies to check besides those running processes load
  CHEAPSHOT_SELFCHECK_AGY_PLUGIN     installed Antigravity plugin (default ~/.gemini/config/plugins/cheapturn)
  CHEAPSHOT_SELFCHECK_CODEX_GUARD    managed Codex guard folder (default /etc/codex/cheapshot)
  CHEAPSHOT_SELFCHECK_AGY_LAUNCHER   generated agy launcher (default ~/.cheapshot/agy-proxy/agy)
  CHEAPSHOT_SELFCHECK_PROXY_CLONES   other checkouts a proxy runs from (the codex desktop launcher's)
  CHEAPSHOT_SELFCHECK_CODEX_PROXY    codex proxy.ts for the live checks (default: the repo's)
  CHEAPSHOT_SELFCHECK_CODEX_BIN      real codex executable (default: codex on PATH)
  CHEAPSHOT_BIN                      cheapturn executable (default: found on PATH)
  CHEAPSHOT_VISION_LOCK              Vision lock file, passed to scripts/vision-lock.sh`;

// ---------- small helpers ----------

const list = v => (v ? v.split(':').filter(Boolean) : []);
const tilde = p => (p && (p === HOME || p.startsWith(HOME + '/')) ? '~' + p.slice(HOME.length) : p);
const sha = file => createHash('sha256').update(fs.readFileSync(file)).digest('hex');
const readJSON = file => JSON.parse(fs.readFileSync(file, 'utf8'));
const exists = p => { try { fs.statSync(p); return true; } catch { return false; } };
const which = name => {
  const r = spawnSync('/bin/sh', ['-c', 'command -v "$1"', 'sh', name], { encoding: 'utf8' });
  return r.status === 0 ? r.stdout.trim() : null;
};
const row = (check, status, detail = '', fix = '') => ({ check, status, detail, fix });
// The live fixture's fake key, in any case or spacing (the clients use the same test).
const leaked = s => String(s).replace(/[^A-Za-z0-9]/g, '').toUpperCase().includes('ABCDEFGHIJKLMNOP');

// Tracked files of one folder of the checkout, relative to that folder. tests/ is left out: an
// install may omit it, and it does not change what runs.
export function sourceFiles(repo, dir) {
  const out = execFileSync('git', ['-C', repo, 'ls-files', '-z', '--', dir], { encoding: 'utf8' });
  return out.split('\0').filter(Boolean)
    .map(f => path.relative(dir, f))
    .filter(f => !f.startsWith('tests/') && f !== '.gitignore');
}

// Compares the checkout's copy of a folder with an installed copy. Extra files in the install are
// ignored (Claude Code writes types/, a clone keeps .git). Returns the first few differences.
export function compareTree(repo, dir, installed) {
  const diffs = [];
  for (const f of sourceFiles(repo, dir)) {
    const a = path.join(repo, dir, f), b = path.join(installed, f);
    if (!exists(b)) diffs.push(`missing ${f}`);
    else if (sha(a) !== sha(b)) diffs.push(`differs ${f}`);
  }
  return diffs;
}
const diffNote = d => d.slice(0, 2).join(', ') + (d.length > 2 ? ` (+${d.length - 2} more)` : '');

function manifestVersion(file) {
  try { return readJSON(file).version ?? '?'; } catch { return '?'; }
}

// ---------- inventory ----------

// The checkout is the reference, so a WARN row says when it has local edits in the compared folders
// or is not at the local origin/main ref (no fetch is made). A WARN does not change the exit code.
export function checkoutRow(repo) {
  const git = (...a) => { try { return execFileSync('git', ['-C', repo, ...a], { encoding: 'utf8' }).trim(); } catch { return null; } };
  const dirty = git('status', '--porcelain', '--', 'plugin', 'paste-plugin', 'agy-plugin', 'codex-guard', 'codex-plugin', 'agy-proxy', 'codex-proxy', 'Sources/CheapshotCore/Version.swift');
  const head = git('rev-parse', 'HEAD'), main = git('rev-parse', '--verify', '-q', 'origin/main');
  const short = (head ?? '?').slice(0, 7);
  if (dirty) return row(`checkout (${tilde(repo)})`, 'WARN', `uncommitted changes in compared folders: ${dirty.split('\n').length} file(s)`, `git -C "${repo}" stash  # or run from a clean clone of main`);
  if (!main) return row(`checkout (${tilde(repo)})`, 'PASS', `at ${short}; no origin/main ref to compare`);
  return head === main
    ? row(`checkout (${tilde(repo)})`, 'PASS', `at ${short} = origin/main (as last fetched)`)
    : row(`checkout (${tilde(repo)})`, 'WARN', `at ${short}, origin/main is ${main.slice(0, 7)}: results compare with this checkout`, `git -C "${repo}" fetch origin && git -C "${repo}" checkout --detach origin/main`);
}

const PLUGINS = { cheapturn: 'plugin', 'cheapturn-paste': 'paste-plugin' };
// Their ids before 0.8.0. Old and new must not both be on.
const OLD_PLUGINS = { cheapshot: 'cheapturn', 'cheapshot-paste': 'cheapturn-paste' };

// Claude Code plugins installed from the marketplace, one row per distinct install per home.
export function claudePluginRows(repo, homes) {
  const rows = [];
  const seenFiles = new Set();
  for (const home of homes) {
    const file = path.join(home, 'plugins', 'installed_plugins.json');
    if (!exists(file)) continue;
    const real = fs.realpathSync(file);
    if (seenFiles.has(real)) continue;
    seenFiles.add(real);
    let data; try { data = readJSON(file); } catch { rows.push(row(`claude plugins (${tilde(home)})`, 'FAIL', 'installed_plugins.json does not parse')); continue; }
    const env = path.resolve(home) === path.join(HOME, '.claude') ? '' : `CLAUDE_CONFIG_DIR=${tilde(home)} `;
    for (const [name, dir] of Object.entries(PLUGINS)) {
      const want = manifestVersion(path.join(repo, dir, '.claude-plugin', 'plugin.json'));
      const entries = data.plugins?.[`${name}@${MARKET}`] ?? [];
      const seen = new Set();
      for (const e of entries) {
        const key = `${e.installPath}|${e.scope}|${e.projectPath ?? ''}`;
        if (seen.has(key)) continue;
        seen.add(key);
        const where = `${tilde(home)}, ${e.scope}${e.projectPath ? ' ' + tilde(e.projectPath) : ''}`;
        // `claude plugin update` acts on user scope unless told otherwise; a project or local
        // install is updated from inside that project.
        const cd = e.projectPath && e.scope !== 'user' ? `cd "${e.projectPath}" && ` : '';
        const scope = e.scope && e.scope !== 'user' ? ` --scope ${e.scope}` : '';
        const fix = `${cd}${env}claude plugin marketplace update ${MARKET} && ${env}claude plugin update ${name}@${MARKET}${scope}  # then start a new session`;
        if (!e.installPath || !exists(e.installPath)) { rows.push(row(`claude plugin ${name} (${where})`, 'FAIL', `install path missing: ${tilde(e.installPath)}`, fix)); continue; }
        const d = compareTree(repo, dir, e.installPath);
        const detail = `installed ${e.version}, repo ${want}`;
        rows.push(d.length || e.version !== want
          ? row(`claude plugin ${name} (${where})`, 'FAIL', `${detail}; ${d.length ? diffNote(d) : 'version differs'}`, fix)
          : row(`claude plugin ${name} (${where})`, 'PASS', detail));
      }
      if (!entries.length) rows.push(row(`claude plugin ${name} (${tilde(home)})`, 'SKIP', 'not installed'));
    }
    for (const [old, name] of Object.entries(OLD_PLUGINS)) {
      if (data.plugins?.[`${old}@${MARKET}`]?.length) rows.push(row(`claude plugin ${old} (${tilde(home)})`, 'FAIL', `old id, now ${name}`,
        `${env}claude plugin uninstall ${old}@${MARKET}; ${env}claude plugin marketplace update ${MARKET} && ${env}claude plugin install ${name}@${MARKET}  # then start a new session`));
    }
  }
  if (!seenFiles.size) rows.push(row('claude plugins', 'SKIP', 'no installed_plugins.json in ' + homes.map(tilde).join(', ')));
  return rows;
}

// --plugin-dir copies: those named in the environment plus those running claude processes load.
// Only lines where claude is the executable or the script node runs (an npm install shows as
// "node .../claude"), so prose that mentions the flag in another process's arguments is not read.
// Every value is kept; pluginDirRows turns a relative one into a WARN.
export function pluginDirsFromPs(psText) {
  const dirs = new Set();
  for (const line of psText.split('\n')) {
    if (!line.trim().split(/\s+/).slice(0, 2).some(t => path.basename(t) === 'claude')) continue;
    for (const m of line.matchAll(/--plugin-dir[= ](\S+)/g)) dirs.add(m[1]);
  }
  return [...dirs];
}
function pluginDirRows(repo, extra) {
  let ps = '';
  try { ps = execFileSync('ps', ['-axo', 'command='], { encoding: 'utf8', maxBuffer: 32 << 20 }); } catch { /* no ps: env list only */ }
  const abs = d => path.resolve(d.replace(/^~(?=\/)/, HOME));
  const configured = new Set(extra.map(abs));
  const rows = [];
  // ps gives no process cwd, so a relative --plugin-dir cannot be resolved here: say so, never
  // resolve it against this script's cwd (that could compare the checkout with itself).
  const fromPs = pluginDirsFromPs(ps).filter(d => {
    if (path.isAbsolute(d) || d.startsWith('~/')) return true;
    rows.push(row(`--plugin-dir ${d}`, 'WARN', 'relative path in a running process; cannot resolve it', 'name the folder in CHEAPSHOT_SELFCHECK_PLUGIN_DIRS'));
    return false;
  });
  const dirs = [...new Set([...configured, ...fromPs.map(abs)])];
  for (const d of dirs) {
    let name; try { name = readJSON(path.join(d, '.claude-plugin', 'plugin.json')).name; } catch { /* not a plugin */ }
    const src = PLUGINS[name] ?? PLUGINS[OLD_PLUGINS[name]];
    // A folder named in CHEAPSHOT_SELFCHECK_PLUGIN_DIRS must be one of ours; one found in ps may be
    // another plugin, which is not ours to check.
    if (!src) { if (configured.has(d)) rows.push(row(`--plugin-dir (${tilde(d)})`, 'FAIL', 'configured, but no cheapturn plugin.json there')); continue; }
    const want = manifestVersion(path.join(repo, src, '.claude-plugin', 'plugin.json'));
    const have = manifestVersion(path.join(d, '.claude-plugin', 'plugin.json'));
    const diffs = compareTree(repo, src, d);
    const fix = `rsync -a "${repo}/${src}/" "${d}/"  # then restart every client that loads it with --plugin-dir`;
    rows.push(diffs.length
      ? row(`--plugin-dir ${name} (${tilde(d)})`, 'FAIL', `copy ${have}, repo ${want}; ${diffNote(diffs)}`, fix)
      : row(`--plugin-dir ${name} (${tilde(d)})`, 'PASS', `copy ${have}, repo ${want}`));
  }
  if (!rows.length) rows.push(row('--plugin-dir copies', 'SKIP', 'none running or configured'));
  return rows;
}

function agyPluginRow(repo, dir) {
  if (!exists(dir)) return row('agy plugin', 'SKIP', `not installed at ${tilde(dir)}`);
  const want = manifestVersion(path.join(repo, 'agy-plugin', 'plugin.json'));
  const have = manifestVersion(path.join(dir, 'plugin.json'));
  const diffs = compareTree(repo, 'agy-plugin', dir);
  return diffs.length
    ? row(`agy plugin (${tilde(dir)})`, 'FAIL', `installed ${have}, repo ${want}; ${diffNote(diffs)}`,
        `agy plugin validate --strict "${repo}/agy-plugin" && agy plugin install "${repo}/agy-plugin"  # then start a new session`)
    : row(`agy plugin (${tilde(dir)})`, 'PASS', `installed ${have}, repo ${want}`);
}

// The plugin's folder before 0.8.0. Old and new must not both be there.
function oldAgyPluginRows(dir) {
  return exists(dir) ? [row(`agy plugin (${tilde(dir)})`, 'FAIL', 'old id, now cheapturn', `rm -r "${dir}"  # then install agy-plugin and start a new session`)] : [];
}

// The managed guard files are root-owned copies of two repo files (codex-image-guard.md).
function codexGuardRows(repo, dir) {
  if (!exists(dir)) return [row('codex guard', 'SKIP', `no managed folder at ${dir}`)];
  const files = { 'guard.py': 'codex-guard/guard.py', 'cheapshot-view-image.sh': 'codex-plugin/hooks/cheapshot-view-image.sh' };
  const fix = `sudo install -o root -g wheel -m 644 "${repo}/codex-guard/guard.py" "${repo}/codex-plugin/hooks/cheapshot-view-image.sh" "${dir}/"  # then: codex app-server daemon restart`;
  return Object.entries(files).map(([name, src]) => {
    const inst = path.join(dir, name);
    if (!exists(inst)) return row(`codex guard ${name}`, 'FAIL', `missing in ${dir}`, fix);
    const a = sha(path.join(repo, src)), b = sha(inst);
    return a === b
      ? row(`codex guard ${name}`, 'PASS', `sha256 ${b.slice(0, 12)} matches`)
      : row(`codex guard ${name}`, 'FAIL', `sha256 ${b.slice(0, 12)}, repo ${a.slice(0, 12)}`, fix);
  });
}

// A generated agy launcher names the proxy.ts it runs; the checkout around it is the proxy clone.
export function launcherClone(launcherText) {
  const m = launcherText.match(/'([^']+)\/agy-proxy\/src\/proxy\.ts'/);
  return m ? m[1] : null;
}
function proxyRows(repo, launcher, clones) {
  const rows = [];
  const all = new Map(); // clone -> where it was named
  if (launcher && exists(launcher)) {
    const c = launcherClone(fs.readFileSync(launcher, 'utf8'));
    if (!c) rows.push(row(`agy launcher (${tilde(launcher)})`, 'FAIL', 'names no agy-proxy/src/proxy.ts',
      `node "${repo}/agy-proxy/src/make-launcher.ts" "${path.dirname(launcher)}" --agy "$(command -v agy)"`));
    else all.set(c, 'agy launcher');
  }
  for (const c of clones) all.set(path.resolve(c), all.get(path.resolve(c)) ?? 'configured');
  for (const [clone, from] of all) {
    if (!exists(clone)) { rows.push(row(`proxy clone (${tilde(clone)})`, 'FAIL', `${from} points at a missing checkout`,
      `git clone https://github.com/all-caps-dev/cheapturn.git "${clone}"  # or regenerate the launcher from another clone`)); continue; }
    let head = '?';
    try { head = execFileSync('git', ['-C', clone, 'rev-parse', '--short', 'HEAD'], { encoding: 'utf8' }).trim(); } catch { /* not git */ }
    const diffs = [...compareTree(repo, 'agy-proxy/src', path.join(clone, 'agy-proxy/src')).map(d => 'agy-proxy/src ' + d),
                   ...compareTree(repo, 'codex-proxy/src', path.join(clone, 'codex-proxy/src')).map(d => 'codex-proxy/src ' + d)];
    rows.push(diffs.length
      ? row(`proxy clone (${tilde(clone)}, ${from})`, 'FAIL', `at ${head}; ${diffNote(diffs)}`, `git -C "${clone}" pull --ff-only  # then restart the clients that use the proxy`)
      : row(`proxy clone (${tilde(clone)}, ${from})`, 'PASS', `at ${head}, proxy sources match`));
  }
  if (!rows.length) rows.push(row('proxy clones', 'SKIP', 'no agy launcher or configured clone'));
  return rows;
}

const vparts = v => String(v).split(/[+-]/)[0].split('.').map(n => parseInt(n, 10) || 0);
export function cmpVersion(a, b) {
  const x = vparts(a), y = vparts(b);
  for (let i = 0; i < 3; i++) if ((x[i] ?? 0) !== (y[i] ?? 0)) return (x[i] ?? 0) - (y[i] ?? 0);
  return 0;
}

function binaryRows(repo, bin) {
  const fix = 'brew update && brew upgrade all-caps-dev/tap/cheapturn  # then the Claude Code plugins (install/AGENT-INSTALL.md)';
  if (!bin || !exists(bin)) return [row('cheapturn binary', 'FAIL', 'not found', 'brew install all-caps-dev/tap/cheapturn')];
  const src = fs.readFileSync(path.join(repo, 'Sources/CheapshotCore/Version.swift'), 'utf8');
  const want = src.match(/cheapshotBaseVersion\s*=\s*"([^"]+)"/)?.[1] ?? '?';
  const have = spawnSync(bin, ['--version'], { encoding: 'utf8' }).stdout.trim();
  const help = spawnSync(bin, ['--help'], { encoding: 'utf8' }).stdout;
  const missing = SUBCOMMANDS.filter(s => !new RegExp(`(?:cheapturn|cheapshot) ${s.replace(/[-]/g, '\\-')}(\\s|$)`, 'm').test(help));
  return [
    cmpVersion(have, want) < 0
      ? row(`cheapturn binary (${tilde(bin)})`, 'FAIL', `${have}, repo ${want}`, fix)
      : row(`cheapturn binary (${tilde(bin)})`, 'PASS', `${have}, repo ${want}${cmpVersion(have, want) > 0 ? ' (binary is newer: is the checkout current?)' : ''}`),
    missing.length
      ? row('cheapturn subcommands', 'FAIL', `missing: ${missing.join(', ')}`, fix)
      : row('cheapturn subcommands', 'PASS', SUBCOMMANDS.join(' ')),
  ];
}

function mcpRow(repo) {
  const files = ['plugin/.mcp.json', 'codex-plugin/mcp.json', 'agy-plugin/mcp_config.json'];
  const pins = new Set(files.map(f => fs.readFileSync(path.join(repo, f), 'utf8').match(/cheapturn-mcp@([0-9][^"]*)/)?.[1] ?? '?'));
  const pkg = manifestVersion(path.join(repo, 'mcp/package.json'));
  const r = spawnSync('npm', ['view', 'cheapturn-mcp', 'version'], { encoding: 'utf8', timeout: 30000 });
  const npm = r.status === 0 ? r.stdout.trim() : null;
  const pin = [...pins].join('/');
  if (pins.size !== 1) return row('cheapturn-mcp pin', 'FAIL', `plugins pin different versions: ${pin}`, `pin one published version in ${files.join(', ')}`);
  if (!npm) return row('cheapturn-mcp pin', 'SKIP', `pin ${pin}, repo ${pkg}; npm not reachable`);
  if (pin === npm) return row('cheapturn-mcp pin', 'PASS', `pin ${pin} = npm latest, repo ${pkg}`);
  // A newer release before the pin bump lands is not a stale install: WARN. Only a pin that npm
  // does not have fails, since every plugin would then fail to start its MCP server.
  const pv = spawnSync('npm', ['view', `cheapturn-mcp@${pin}`, 'version'], { encoding: 'utf8', timeout: 30000 });
  if (pv.error || pv.status !== 0) return row('cheapturn-mcp pin', 'WARN', `pin ${pin}, npm latest ${npm}; could not check whether ${pin} is published`);
  const published = pv.stdout.trim();
  return published
    ? row('cheapturn-mcp pin', 'WARN', `pin ${pin}, npm latest ${npm}, repo ${pkg}`)
    : row('cheapturn-mcp pin', 'FAIL', `pin ${pin} is not published on npm (latest ${npm})`, `pin a published cheapturn-mcp version in ${files.join(', ')}`);
}

// ---------- local and live checks ----------

// Runs a command (through vision-lock.sh when it uses Vision), saves its masked output to the log
// dir and returns { status, out }.
function run(ctx, name, cmd, args, { vision = false, env = {}, cwd, timeout = 600000 } = {}) {
  const argv = vision ? [path.join(ctx.repo, 'scripts/vision-lock.sh'), cmd, ...args] : [cmd, ...args];
  const r = spawnSync(vision ? '/bin/sh' : argv[0], vision ? argv : argv.slice(1),
    { encoding: 'utf8', cwd, timeout, env: { ...process.env, ...env }, maxBuffer: 64 << 20 });
  const out = ((r.stdout ?? '') + (r.stderr ?? '')).split('\n').map(l => (leaked(l) ? '<line withheld: fake key detected>' : l)).join('\n');
  fs.writeFileSync(path.join(ctx.logDir, name + '.log'), out + `\nexit=${r.status ?? r.signal}\n`);
  return { status: r.status, out };
}
const result = out => { try { return JSON.parse(out.match(/^SELFCHECK_RESULT (.*)$/m)?.[1] ?? 'null'); } catch { return null; } };

function localRows(ctx) {
  const rows = [];
  const claude = which('claude');
  if (!claude) rows.push(row('paste plugin tests', 'SKIP', 'claude not on PATH'));
  else {
    const r = run(ctx, 'paste-plugin-test', claude, ['plugin', 'test', path.join(ctx.repo, 'paste-plugin')]);
    const n = r.out.match(/(\d+) pass\s+(\d+) fail/);
    rows.push(r.status === 0 ? row('paste plugin tests', 'PASS', n ? `${n[1]} pass` : 'exit 0')
      : row('paste plugin tests', 'FAIL', n ? `${n[2]} fail` : `exit ${r.status}`, `see ${tilde(ctx.logDir)}/paste-plugin-test.log`));
  }
  if (!ctx.bin) rows.push(row('#pixels hook test', 'SKIP', 'no cheapturn binary'));
  else {
    const r = run(ctx, 'pixels-hook-test', 'sh', [path.join(ctx.repo, 'plugin/tests/test-pixels.sh')], { vision: true, env: { PIXELS_BIN: ctx.bin } });
    const fails = (r.out.match(/^FAIL/gm) ?? []).length, oks = (r.out.match(/^ok /gm) ?? []).length;
    rows.push(r.status === 0 ? row('#pixels hook test (real binary)', 'PASS', `${oks} ok`)
      : row('#pixels hook test (real binary)', 'FAIL', `${fails || 'exit ' + r.status} failed`, `see ${tilde(ctx.logDir)}/pixels-hook-test.log`));
  }
  return rows;
}

// Pass rules for the live checks. Every one also needs the raw key never to appear.
export function judgeCodex(mode, r) {
  if (!r) return ['FAIL', 'client printed no result'];
  if (r.rawSeen) return ['FAIL', 'RAW KEY reached the output'];
  if (r.timedOut) return ['FAIL', 'timed out'];
  if (mode === 'image') return r.proxyMarker && r.forwarded0 && r.text.includes('[AWS_KEY]')
    ? ['PASS', `model quoted "${r.text.slice(0, 40)}", 0 image items forwarded`]
    : ['FAIL', `proxy ${r.proxyMarker ?? 'absent'}, text "${r.text.slice(0, 60)}"${r.turnError ? ', error ' + r.turnError.slice(0, 80) : ''}`];
  if (mode === 'pixels') return /#pixels is not supported in Codex/.test(r.turnError ?? '')
    ? ['PASS', 'turn refused with the #pixels message'] : ['FAIL', `not refused: ${(r.turnError ?? r.text).slice(0, 80)}`];
  const all = Array.isArray(r.modalities) ? r.modalities : [];
  const img = all.filter(m => m.includes('image')).length;
  return all.length && !img
    ? ['PASS', `text-only catalog (${all.length} models), no raw key`]
    : ['FAIL', all.length ? `${img} of ${all.length} models accept images` : 'empty model list'];
}
export function judgeAgy(r) {
  if (!r) return ['FAIL', 'client printed no result'];
  if (r.rawSeen) return ['FAIL', 'RAW KEY reached the output'];
  if (r.timedOut) return ['FAIL', 'timed out'];
  return r.proxyMarker && r.forwarded0 && r.text.includes('[AWS_KEY]')
    ? ['PASS', `model quoted "${r.text.slice(0, 40)}", 0 image items forwarded`]
    : ['FAIL', `proxy ${r.proxyMarker ?? 'absent'}, text "${r.text.slice(0, 60)}"${r.error ? ', error ' + r.error.slice(0, 80) : ''}`];
}

function liveRows(ctx, launcher) {
  const rows = [];
  const fixture = path.join(HERE, 'fixtures/aws-key.png');
  const cwd = fs.mkdtempSync(path.join(os.tmpdir(), 'cheapshot-selfcheck-cwd-'));
  const codex = process.env.CHEAPSHOT_SELFCHECK_CODEX_BIN || which('codex');
  const env = { CHEAPSHOT_SELFCHECK_CWD: cwd, CHEAPSHOT_BIN: ctx.bin ?? '' };
  if (!codex) rows.push(row('live codex', 'SKIP', 'codex not found'));
  else {
    const proxy = process.env.CHEAPSHOT_SELFCHECK_CODEX_PROXY || path.join(ctx.repo, 'codex-proxy/src/proxy.ts');
    for (const mode of ['image', 'pixels', 'direct']) {
      // Without the managed guard the engine is not meant to be text-only: nothing to check.
      if (mode === 'direct' && !exists(ctx.guard)) { rows.push(row('live codex app-server, no proxy', 'SKIP', `no managed guard at ${ctx.guard}`)); continue; }
      const r = run(ctx, `live-codex-${mode}`, process.execPath, [path.join(HERE, 'codex-client.mjs'), mode, fixture],
        { vision: true, env: { ...env, CHEAPSHOT_SELFCHECK_CODEX_BIN: codex, CHEAPSHOT_SELFCHECK_CODEX_PROXY: proxy } });
      const [status, detail] = judgeCodex(mode, result(r.out));
      const label = { image: 'live codex-proxy, image', pixels: 'live codex-proxy, #pixels', direct: 'live codex app-server, no proxy' }[mode];
      rows.push(row(label, status, detail, status === 'FAIL' ? `see ${tilde(ctx.logDir)}/live-codex-${mode}.log` : ''));
    }
  }
  if (!launcher || !exists(launcher)) rows.push(row('live agy launcher, ACP', 'SKIP', 'no generated agy launcher'));
  else {
    const r = run(ctx, 'live-agy-acp', process.execPath, [path.join(HERE, 'acp-client.mjs'), launcher, fixture], { vision: true, env, cwd });
    const [status, detail] = judgeAgy(result(r.out));
    rows.push(row('live agy launcher, ACP', status, detail, status === 'FAIL' ? `see ${tilde(ctx.logDir)}/live-agy-acp.log` : ''));
  }
  fs.rmSync(cwd, { recursive: true, force: true });
  return rows;
}

// ---------- output ----------

export function table(rows) {
  const cell = s => String(s).replace(/\|/g, '\\|');
  const lines = ['| # | Check | Result | Detail |', '|---|---|---|---|'];
  rows.forEach((r, i) => lines.push(`| ${i + 1} | ${cell(r.check)} | ${r.status} | ${cell(r.detail)} |`));
  const fixes = rows.map((r, i) => (r.status !== 'PASS' && r.fix ? `${i + 1}. ${r.fix}` : null)).filter(Boolean);
  if (fixes.length) lines.push('', 'Fixes (not run):', ...fixes);
  return lines.join('\n');
}

function main(argv) {
  const opts = { live: false, local: true, repo: path.resolve(HERE, '../..'), logDir: null };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--live') opts.live = true;
    else if (a === '--no-local') opts.local = false;
    else if (a === '--repo') opts.repo = path.resolve(argv[++i] ?? '');
    else if (a === '--log-dir') opts.logDir = path.resolve(argv[++i] ?? '');
    else if (a === '-h' || a === '--help') { console.log(USAGE); return 0; }
    else { console.error(`unknown argument: ${a}\n${USAGE}`); return 2; }
  }
  if (!exists(path.join(opts.repo, 'Sources/CheapshotCore/Version.swift'))) { console.error(`not a cheapturn checkout: ${opts.repo}`); return 2; }
  const ctx = {
    repo: opts.repo,
    bin: process.env.CHEAPSHOT_BIN || which('cheapshot'),
    logDir: opts.logDir ?? fs.mkdtempSync(path.join(os.tmpdir(), 'cheapshot-selfcheck-')),
    guard: process.env.CHEAPSHOT_SELFCHECK_CODEX_GUARD || '/etc/codex/cheapshot',
  };
  fs.mkdirSync(ctx.logDir, { recursive: true });
  const env = process.env;
  const launcher = env.CHEAPSHOT_SELFCHECK_AGY_LAUNCHER || path.join(HOME, '.cheapshot/agy-proxy/agy');
  const head = execFileSync('git', ['-C', ctx.repo, 'rev-parse', '--short', 'HEAD'], { encoding: 'utf8' }).trim();
  console.log(`cheapturn selfcheck, ${new Date().toISOString().replace(/\.\d+Z$/, 'Z')}, repo ${tilde(ctx.repo)} at ${head}`);

  const rows = [
    checkoutRow(ctx.repo),
    ...claudePluginRows(ctx.repo, list(env.CHEAPSHOT_SELFCHECK_CLAUDE_HOMES).length ? list(env.CHEAPSHOT_SELFCHECK_CLAUDE_HOMES) : [path.join(HOME, '.claude')]),
    ...pluginDirRows(ctx.repo, list(env.CHEAPSHOT_SELFCHECK_PLUGIN_DIRS)),
    agyPluginRow(ctx.repo, env.CHEAPSHOT_SELFCHECK_AGY_PLUGIN || path.join(HOME, '.gemini/config/plugins/cheapturn')),
    ...oldAgyPluginRows(path.join(HOME, '.gemini/config/plugins/cheapshot')),
    ...codexGuardRows(ctx.repo, ctx.guard),
    ...proxyRows(ctx.repo, launcher, list(env.CHEAPSHOT_SELFCHECK_PROXY_CLONES)),
    ...binaryRows(ctx.repo, ctx.bin),
    mcpRow(ctx.repo),
  ];
  if (opts.local) rows.push(...localRows(ctx));
  if (opts.live) rows.push(...liveRows(ctx, launcher));

  console.log(table(rows));
  const failed = rows.some(r => r.status === 'FAIL');
  if (failed || opts.logDir) console.log(`\nLogs (masked): ${ctx.logDir}`);
  else fs.rmSync(ctx.logDir, { recursive: true, force: true });
  return failed ? 1 : 0;
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) process.exit(main(process.argv.slice(2)));
