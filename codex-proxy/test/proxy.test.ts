// TypeScript. Tests for codex-proxy, run with (from codex-proxy/):
//   node --test test/proxy.test.ts
//
// Each test starts the real proxy as a child process in front of a fake `codex app-server`
// (test/fake-bin/codex, which logs every line it receives) and a fake cheapshot
// (test/fake-bin/cheapshot, canned redacted output). No real image is read: the localImage file
// is a few synthetic bytes.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { chmodSync, mkdtempSync, readFileSync, existsSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createInterface } from 'node:readline'
import { fileURLToPath } from 'node:url'

import { PROXY_MARKER, cheapshotOcr } from '../src/proxy.ts'

const here = fileURLToPath(new URL('.', import.meta.url))
const PROXY = join(here, '..', 'src', 'proxy.ts')
const FAKE_BIN = join(here, 'fake-bin')

type Msg = { id?: unknown; method?: string; params?: any; result?: any; error?: any }

/** Starts the proxy with the fakes; returns a send/receive pair and the log paths. */
function start(argv: readonly string[], extraEnv: Record<string, string> = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'codex-proxy-test-'))
  const engineLog = join(dir, 'engine.jsonl')
  const proxyLog = join(dir, 'proxy.log')
  const image = join(dir, 'shot.png')
  const argsLog = join(dir, 'cheapshot-args.log')
  writeFileSync(image, 'synthetic bytes, not a real image') // the fake cheapshot never reads it
  const child = spawn(process.execPath, [PROXY, ...argv], {
    env: {
      ...process.env,
      CHEAPSHOT_CODEX_BIN: join(FAKE_BIN, 'codex'),
      CHEAPSHOT_BIN: join(FAKE_BIN, 'cheapshot'),
      CHEAPSHOT_CODEX_PROXY_LOG: proxyLog,
      FAKE_CODEX_LOG: engineLog,
      FAKE_CHEAPSHOT_ARGS: argsLog,
      ...extraEnv,
    },
    stdio: ['pipe', 'pipe', 'pipe'],
  })
  const waiting = new Map<string, (m: Msg) => void>()
  const notifications: Msg[] = []
  createInterface({ input: child.stdout }).on('line', line => {
    const m = JSON.parse(line) as Msg
    if (m.id === undefined) notifications.push(m)
    waiting.get(String(m.id))?.(m)
  })
  /** Sends one request and resolves with the answer that carries its id. */
  const request = (id: number, method: string, params: unknown) =>
    new Promise<Msg>(resolve => {
      waiting.set(String(id), resolve)
      child.stdin.write(JSON.stringify({ id, method, params }) + '\n')
    })
  const engineLines = () =>
    existsSync(engineLog) ? readFileSync(engineLog, 'utf8').trim().split('\n').map(l => JSON.parse(l)) : []
  const stop = () => child.kill()
  return { request, notifications, engineLines, proxyLog, argsLog, image, stop }
}

test('a localImage item leaves as redacted text and no image item is forwarded', async t => {
  // The desktop app's own engine command line: options before and after the subcommand.
  const p = start(['-c', 'features.code_mode_host=true', 'app-server', '--analytics-default-enabled'])
  t.after(p.stop)

  // model/list: the client sees image input and the marker a launcher checks.
  const list = await p.request(1, 'model/list', {})
  assert.deepEqual(list.result.data[0].inputModalities, ['text', 'image'])
  assert.equal(list.result.cheapshotProxy, PROXY_MARKER)

  const turn = await p.request(2, 'turn/start', {
    threadId: 'thr_1',
    input: [{ type: 'text', text: 'what does this say?' }, { type: 'localImage', path: p.image }],
  })
  assert.equal(turn.result.turn.id, 'turn_1')
  assert.equal(p.notifications.length, 1)
  const hook = p.notifications[0]!
  assert.equal(hook.method, 'hook/completed')
  assert.equal(hook.params.threadId, 'thr_1')
  assert.equal(hook.params.turnId, null)
  assert.equal(hook.params.run.scope, 'thread')
  assert.equal(hook.params.run.status, 'completed')
  assert.deepEqual(hook.params.run.entries, [
    { kind: 'warning', text: 'cheapshot -99% (1500→12 tok), 1 secret redacted' },
  ])
  assert.doesNotMatch(JSON.stringify(hook), /hello world|AWS_KEY|shot\.png/)
  assert.deepEqual(p.engineLines().map(m => m.method), ['model/list', 'turn/start'])

  const sent = p.engineLines().find(m => m.method === 'turn/start')
  assert.deepEqual(sent.params.input, [
    { type: 'text', text: 'what does this say?' },
    { type: 'text', text: '[image 1, read on device by cheapshot: OCR text, secrets redacted]\nhello world\nkey [AWS_KEY]\n[end of image 1]', text_elements: [] },
  ])
  assert.match(readFileSync(p.proxyLog, 'utf8'), /turn\/start: 1 image item\(s\) sent as redacted text; image items forwarded: 0; tokens saved: 1488\n/)
  // The read is tagged so `cheapshot --ledger --by-session` shows a codex-proxy row.
  assert.equal(readFileSync(p.argsLog, 'utf8'), `--json --session codex-proxy -- ${p.image}\n`)
})

test('with redaction switched off the text goes on and every line says so; any other unredacted read is refused', async t => {
  const input = (image: string) => ({ threadId: 'thr_1', input: [{ type: 'localImage', path: image }] })
  const off = start(['app-server'], { FAKE_CHEAPSHOT_REDACTED: '"redacted":false,"redaction_switch":"off"' })
  t.after(off.stop)
  await off.request(2, 'turn/start', input(off.image))
  const sent = off.engineLines().find(m => m.method === 'turn/start')
  assert.match(sent.params.input[0].text, /^\[image 1, .*OCR text, NOT redacted: the user turned redaction off\]\n/)
  assert.equal(off.notifications[0]!.params.run.entries[0].text, 'cheapshot -99% (1500→12 tok), redaction is OFF')
  assert.match(readFileSync(off.proxyLog, 'utf8'), /sent as text, redaction OFF;/)

  const raw = start(['app-server'], { FAKE_CHEAPSHOT_REDACTED: '"redacted":false' })
  t.after(raw.stop)
  assert.match((await raw.request(2, 'turn/start', input(raw.image))).error.message, /did not say it redacted/)
})

test('when OCR fails the whole turn is rejected and nothing is forwarded', async t => {
  const p = start(['app-server'], { FAKE_CHEAPSHOT_EXIT: '1' })
  t.after(p.stop)

  const turn = await p.request(2, 'turn/start', {
    threadId: 'thr_1',
    input: [{ type: 'text', text: 'what does this say?' }, { type: 'localImage', path: p.image }],
  })
  assert.equal(turn.error.code, -32000)
  assert.match(turn.error.message, /message not sent/)

  // Lines go to the engine in order, so once this later request is answered the rejected turn
  // would already be in the engine's log if it had been forwarded.
  await p.request(3, 'model/list', {})
  assert.deepEqual(p.engineLines().map(m => m.method), ['model/list'])
  assert.deepEqual(p.notifications, [])
})

test('an engine error on a converted turn sends no savings row', async t => {
  const p = start(['app-server'], { FAKE_CODEX_TURN_ERROR: '1' })
  t.after(p.stop)

  const turn = await p.request(2, 'turn/start', {
    threadId: 'thr_1',
    input: [{ type: 'localImage', path: p.image }],
  })
  assert.equal(turn.error.message, 'thread not found')
  assert.deepEqual(p.notifications, [])
})

test('#pixels with an image is refused before any read and nothing is forwarded', async t => {
  const p = start(['app-server'])
  t.after(p.stop)

  const turn = await p.request(2, 'turn/start', {
    threadId: 'thr_1',
    input: [{ type: 'text', text: 'look at the colours #pixels' }, { type: 'localImage', path: p.image }],
  })
  assert.equal(turn.error.code, -32000)
  assert.match(turn.error.message, /#pixels is not supported in Codex/)
  assert.equal(existsSync(p.argsLog), false) // cheapshot never ran

  await p.request(3, 'model/list', {})
  assert.deepEqual(p.engineLines().map(m => m.method), ['model/list'])
})

test('#pixels with no image is ordinary text and is forwarded', async t => {
  const p = start(['app-server'])
  t.after(p.stop)

  const turn = await p.request(2, 'turn/start', { threadId: 'thr_1', input: [{ type: 'text', text: 'what does #pixels do' }] })
  assert.equal(turn.result.turn.id, 'turn_1')
  const sent = p.engineLines().find(m => m.method === 'turn/start')
  assert.equal(sent.params.input[0].text, 'what does #pixels do')
})

/** Runs the real cheapshotOcr against a fake cheapshot that records its arguments, one per line. */
async function argvFor(file: string): Promise<string[]> {
  const dir = mkdtempSync(join(tmpdir(), 'codex-proxy-argv-'))
  const bin = join(dir, 'cheapshot')
  const args = join(dir, 'args')
  writeFileSync(bin, `#!/bin/sh\nprintf '%s\\n' "$@" > '${args}'\necho '{"redacted":true,"results":[{"text":"t"}]}'\n`)
  chmodSync(bin, 0o755)
  const saved = process.env.CHEAPSHOT_BIN
  process.env.CHEAPSHOT_BIN = bin
  try { await cheapshotOcr(file) } finally {
    if (saved === undefined) delete process.env.CHEAPSHOT_BIN
    else process.env.CHEAPSHOT_BIN = saved
  }
  return readFileSync(args, 'utf8').trimEnd().split('\n')
}

test('a localImage path is handed to cheapshot as that file', async () => {
  assert.deepEqual((await argvFor('/tmp/shot.png')).slice(-2), ['--', '/tmp/shot.png'])
})

test('a path named like a flag comes after "--", so cheapshot reads it as a file', async () => {
  assert.deepEqual((await argvFor('--clipboard')).slice(-2), ['--', '--clipboard'])
})
