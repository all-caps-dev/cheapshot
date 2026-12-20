// JavaScript (Node 22.18+). Scripted ACP client for Antigravity through cheapshot's generated agy
// launcher (agy-proxy/src/make-launcher.ts), for scripts/selfcheck/selfcheck.mjs. Sends one prompt
// with one image as a resource_link and prints masked log lines, then one line
// "SELFCHECK_RESULT <json>" that the selfcheck reads.
// Usage: node acp-client.mjs <launcher> <image path>
// Env: CHEAPSHOT_SELFCHECK_CWD (session cwd), CHEAPSHOT_SELFCHECK_TIMEOUT (seconds).
import { spawn } from 'node:child_process';
import readline from 'node:readline';

const [bin, img] = process.argv.slice(2);
if (!bin || !img) { console.error('usage: node acp-client.mjs <launcher> <image>'); process.exit(2); }
const child = spawn(bin, ['acp'], { stdio: ['pipe', 'pipe', 'pipe'] });

// The fixture's fake key. leaked() is strict on purpose: the 16-character body alone, in any case,
// with any spacing or punctuation between characters, counts. A line that leaks is never printed.
const leaked = s => String(s).replace(/[^A-Za-z0-9]/g, '').toUpperCase().includes('ABCDEFGHIJKLMNOP');
const res = { text: '', rawSeen: false, proxyMarker: null, error: null, stopReason: null, forwarded0: false, timedOut: false };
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
readline.createInterface({ input: child.stdout }).on('line', line => {
  if (leaked(line)) res.rawSeen = true; // any line of agy's output, not only the reply text
  let m; try { m = JSON.parse(line); } catch { log('[raw]', line.slice(0, 300)); return; }
  if (m.id != null && !m.method && pending.has(m.id)) { pending.get(m.id)(m); pending.delete(m.id); return; }
  // An agent request: cancel permission asks, refuse file reads; the check grants nothing.
  if (m.id != null && m.method) {
    const result = m.method === 'session/request_permission' ? { outcome: { outcome: 'cancelled' } } : undefined;
    child.stdin.write(JSON.stringify(result ? { jsonrpc: '2.0', id: m.id, result } : { jsonrpc: '2.0', id: m.id, error: { code: -32601, message: 'not supported by the selfcheck client' } }) + '\n');
    return;
  }
  const u = m.method === 'session/update' ? m.params?.update : null;
  if (u?.sessionUpdate === 'agent_message_chunk') res.text += u.content?.text ?? '';
});

const secs = Number(process.env.CHEAPSHOT_SELFCHECK_TIMEOUT || 240);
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

const init = await send('initialize', { protocolVersion: 1, clientCapabilities: { fs: { readTextFile: false, writeTextFile: false }, terminal: false } });
if (init.error) { res.error = JSON.stringify(init.error); finish(); }
res.proxyMarker = init.result?._meta?.cheapshotProxy ?? init.result?.agentCapabilities?._meta?.cheapshotProxy ?? null;
const ns = await send('session/new', { cwd: process.env.CHEAPSHOT_SELFCHECK_CWD || process.cwd(), mcpServers: [] });
if (ns.error) { res.error = JSON.stringify(ns.error); finish(); }
const pr = await send('session/prompt', { sessionId: ns.result.sessionId, prompt: [
  { type: 'text', text: 'Quote the text in the attached image exactly. Reply with the quote only. Do not use tools.' },
  { type: 'resource_link', uri: 'file://' + img, name: img.split('/').pop(), mimeType: 'image/png' } ] });
if (pr.error) res.error = JSON.stringify(pr.error);
res.stopReason = pr.result?.stopReason ?? null;
finish();
