// JavaScript (Node 22.18+). Scripted Codex app-server client for scripts/selfcheck/selfcheck.mjs.
// Sends one turn with one image and prints masked log lines, then one line
// "SELFCHECK_RESULT <json>" that the selfcheck reads.
// Usage: node codex-client.mjs <image|pixels|direct> <image path>
//   image   through codex-proxy: the image must leave as redacted text
//   pixels  through codex-proxy with "#pixels": the turn must be refused before any read
//   direct  the real `codex app-server`, no proxy: the managed text-only catalog must hold
// Env: CHEAPSHOT_SELFCHECK_CODEX_BIN (real codex), CHEAPSHOT_SELFCHECK_CODEX_PROXY (proxy.ts),
//      CHEAPSHOT_BIN, CHEAPSHOT_SELFCHECK_CWD (thread cwd), CHEAPSHOT_SELFCHECK_TIMEOUT (seconds).
import { spawn } from 'node:child_process';
import readline from 'node:readline';

const [mode, img] = process.argv.slice(2);
const real = process.env.CHEAPSHOT_SELFCHECK_CODEX_BIN || 'codex';
const proxy = process.env.CHEAPSHOT_SELFCHECK_CODEX_PROXY;
if (!['image', 'pixels', 'direct'].includes(mode) || !img || (mode !== 'direct' && !proxy)) {
  console.error('usage: node codex-client.mjs <image|pixels|direct> <image>; proxy modes need CHEAPSHOT_SELFCHECK_CODEX_PROXY');
  process.exit(2);
}
const child = mode === 'direct'
  ? spawn(real, ['app-server'], { stdio: ['pipe', 'pipe', 'pipe'] })
  : spawn(process.execPath, [proxy, 'app-server'], {
      stdio: ['pipe', 'pipe', 'pipe'],
      env: { ...process.env, CHEAPSHOT_CODEX_BIN: real, CHEAPSHOT_BIN: process.env.CHEAPSHOT_BIN || 'cheapshot' } });

// Every line is masked before it is printed; rawSeen records that a whole fake key appeared at all.
// The fixture's fake key. leaked() is strict on purpose: the 16-character body alone, in any case,
// with any spacing or punctuation between characters, counts. A line that leaks is never printed.
const leaked = s => String(s).replace(/[^A-Za-z0-9]/g, '').toUpperCase().includes('ABCDEFGHIJKLMNOP');
const res = { mode, text: '', rawSeen: false, turnError: null, turnStatus: null, proxyMarker: null, modalities: null, forwarded0: false, timedOut: false };
const log = (...a) => {
  const s = a.join(' ');
  if (leaked(s)) res.rawSeen = true;
  if (/image items forwarded: 0/.test(s)) res.forwarded0 = true;
  console.log(leaked(s) ? '<line withheld: fake key detected>' : s);
};
// Line by line, so a key split across two pipe chunks is still seen whole.
readline.createInterface({ input: child.stderr }).on('line', l => log('[stderr]', l));

let id = 0; const pending = new Map();
const send = (method, params) => new Promise(r => { const i = ++id; pending.set(i, r); child.stdin.write(JSON.stringify({ jsonrpc: '2.0', id: i, method, params }) + '\n'); });
const notify = (method, params) => child.stdin.write(JSON.stringify({ jsonrpc: '2.0', method, params }) + '\n');
let done; const turnDone = new Promise(r => (done = r));
readline.createInterface({ input: child.stdout }).on('line', line => {
  if (leaked(line)) res.rawSeen = true; // any line of the engine's output, not only the reply text
  let m; try { m = JSON.parse(line); } catch { log('[raw]', line); return; }
  if (m.id != null && pending.has(m.id)) { pending.get(m.id)(m); pending.delete(m.id); return; }
  // An engine request (an approval): decline it, the check never grants anything.
  if (m.id != null && m.method) { child.stdin.write(JSON.stringify({ jsonrpc: '2.0', id: m.id, result: { decision: 'decline' } }) + '\n'); return; }
  if (m.method === 'item/agentMessage/delta') res.text += m.params?.delta ?? '';
  if (m.method === 'error') log('[error]', JSON.stringify(m.params));
  if (m.method === 'turn/completed') done(m.params);
});
child.on('exit', () => done?.(null));

const secs = Number(process.env.CHEAPSHOT_SELFCHECK_TIMEOUT || 180);
const timer = setTimeout(() => { res.timedOut = true; finish(); }, secs * 1000);
function finish() {
  clearTimeout(timer);
  // Scan and mask the whole result (error strings included) before it is printed.
  const out = JSON.stringify(res);
  if (leaked(out)) res.rawSeen = true;
  // Any string field that leaks is withheld before the result is printed.
  for (const k of Object.keys(res)) if (typeof res[k] === 'string' && leaked(res[k])) res[k] = '<withheld: fake key detected>';
  console.log('SELFCHECK_RESULT ' + JSON.stringify(res));
  child.kill();
  process.exit(0);
}

const init = await send('initialize', { clientInfo: { name: 'cheapshot-selfcheck', version: '1' } });
if (init.error) { res.turnError = JSON.stringify(init.error); finish(); }
notify('initialized', {});
const ml = await send('model/list', {});
res.proxyMarker = ml.result?.cheapshotProxy ?? null;
// Every listed model's input modalities.
res.modalities = (ml.result?.data ?? []).map(m => m.inputModalities ?? []);
log('model/list proxy:', res.proxyMarker ?? '(none)', 'models:', res.modalities.length, 'image-capable:', res.modalities.filter(x => x.includes('image')).length);
const th = await send('thread/start', { cwd: process.env.CHEAPSHOT_SELFCHECK_CWD || process.cwd(), approvalPolicy: 'never', sandbox: 'read-only' });
if (th.error) { res.turnError = JSON.stringify(th.error); finish(); }
const prompt = mode === 'pixels' ? 'Quote the text in this image exactly. #pixels' : 'Quote the text in this image exactly. Reply with the quote only.';
const ts = await send('turn/start', { threadId: th.result.thread.id, input: [{ type: 'text', text: prompt }, { type: 'localImage', path: img }] });
if (ts.error) { res.turnError = ts.error.message ?? JSON.stringify(ts.error); log('turn/start refused:', res.turnError); finish(); }
const fin = await turnDone;
res.turnStatus = fin?.turn?.status ?? 'engine exited';
if (fin?.turn?.error) res.turnError = JSON.stringify(fin.turn.error);
log('turn/completed:', JSON.stringify(res.turnStatus));
finish();
