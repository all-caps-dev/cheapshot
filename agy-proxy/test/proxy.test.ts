// TypeScript. Tests for agy-proxy, run with (from agy-proxy/):
//   node --test test/proxy.test.ts
//
// Each test starts the real proxy as a child process in front of a fake `agy acp`
// (test/fake-bin/agy, which logs every line it receives) and a fake cheapshot
// (test/fake-bin/cheapshot, canned redacted output, logs its argv). No real image is read: the
// image bytes are a few synthetic bytes, and the blob is a bare PNG signature.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { mkdtempSync, readFileSync, existsSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createInterface } from 'node:readline'
import { fileURLToPath } from 'node:url'

import { PROXY_MARKER } from '../src/proxy.ts'

const here = fileURLToPath(new URL('.', import.meta.url))
const PROXY = join(here, '..', 'src', 'proxy.ts')
const FAKE_BIN = join(here, 'fake-bin')

type Msg = { id?: unknown; method?: string; params?: any; result?: any; error?: any }

/** Starts the proxy with the fakes; returns a send/receive pair and the log paths. */
function start(extraEnv: Record<string, string> = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'agy-proxy-test-'))
  const agyLog = join(dir, 'agy.jsonl')
  const proxyLog = join(dir, 'proxy.log')
  const ocrArgv = join(dir, 'cheapshot-argv.txt')
  // T3's own launch line: `acp` plus its profile flags.
  const child = spawn(process.execPath, [PROXY, 'acp', '--gemini-dir', dir, '--app-data-dir', 'antigravity-acp'], {
    env: {
      ...process.env,
      CHEAPSHOT_AGY_BIN: join(FAKE_BIN, 'agy'),
      CHEAPSHOT_BIN: join(FAKE_BIN, 'cheapshot'),
      CHEAPSHOT_AGY_PROXY_LOG: proxyLog,
      FAKE_AGY_LOG: agyLog,
      FAKE_CHEAPSHOT_ARGV: ocrArgv,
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
      child.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, method, params }) + '\n')
    })
  const agyLines = () =>
    existsSync(agyLog) ? readFileSync(agyLog, 'utf8').trim().split('\n').map(l => JSON.parse(l)) : []
  const stop = () => child.kill()
  return { request, notifications, agyLines, proxyLog, ocrArgv, stop }
}

/** A prompt as T3 sends it: text with its generated path line, an image block and an unlabelled PNG blob. */
const PROMPT = [
  { type: 'text', text: 'what does this say?\n\n[Attached image "shot.png" is saved at: /tmp/t3-attachments/shot.png]' },
  { type: 'image', mimeType: 'image/png', data: Buffer.from('synthetic bytes, not a real image').toString('base64') },
  { type: 'resource', resource: { uri: 'paste:blob-1', blob: Buffer.from('\x89PNG\r\n\x1a\nsynthetic', 'latin1').toString('base64') } },
]

test('images leave as redacted text, in order, and no image item is forwarded', async t => {
  const p = start()
  t.after(p.stop)

  // initialize: agy said image false; the client sees true and the marker, version kept.
  const init = await p.request(1, 'initialize', { protocolVersion: 2, clientCapabilities: {} })
  assert.equal(init.result.agentCapabilities.promptCapabilities.image, true)
  assert.equal(init.result._meta.cheapshotProxy, PROXY_MARKER)
  assert.equal(init.result.protocolVersion, 2)

  const turn = await p.request(2, 'session/prompt', { sessionId: 'sess_1', prompt: PROMPT })
  assert.equal(turn.result.stopReason, 'end_turn')
  const toolCallId = p.notifications[0]?.params.update.toolCallId
  assert.match(toolCallId, /^cheapshot-/)
  assert.deepEqual(p.notifications, [{
    jsonrpc: '2.0', method: 'session/update',
    params: {
      sessionId: 'sess_1',
      update: {
        sessionUpdate: 'tool_call', toolCallId, kind: 'other', status: 'completed',
        title: 'cheapshot -80% (150→30 tok, 2 imgs), 2 secrets redacted',
      },
    },
  }])
  assert.deepEqual(p.agyLines().map(m => m.method), ['initialize', 'session/prompt'])

  // The exact blocks agy got, in order: no original `data` or `blob` field and no path line survive.
  const sent = p.agyLines().find(m => m.method === 'session/prompt')
  assert.deepEqual(sent.params.prompt, [
    { type: 'text', text: 'what does this say?' },
    { type: 'text', text: '[image 1, read on device by cheapshot: OCR text, secrets redacted]\nfirst image\nkey [AWS_KEY]\n[end of image 1]' },
    { type: 'text', text: '[image 2, read on device by cheapshot: OCR text, secrets redacted]\nsecond image\nkey [AWS_KEY]\n[end of image 2]' },
  ])

  const argv = readFileSync(p.ocrArgv, 'utf8').trim().split('\n')
  assert.equal(argv.length, 2)
  for (const a of argv) assert.match(a, /^--json --session agy-proxy \S/)

  // (100 - 10) for the first read plus (50 - 20) for the second.
  const log = readFileSync(p.proxyLog, 'utf8')
  assert.match(log, new RegExp(`${PROXY_MARKER} initialized\n`))
  assert.match(log, /session\/prompt: 2 image item\(s\) sent as redacted text; image items forwarded: 0; tokens saved: 120\n/)
})

test('with redaction switched off the text goes on and every line says so; any other unredacted read is refused', async t => {
  const off = start({ FAKE_CHEAPSHOT_REDACTED: '"redacted":false,"redaction_switch":"off"' })
  t.after(off.stop)
  await off.request(2, 'session/prompt', { sessionId: 'sess_1', prompt: PROMPT })
  const sent = off.agyLines().find(m => m.method === 'session/prompt')
  assert.match(sent.params.prompt[1].text, /^\[image 1, .*OCR text, NOT redacted: the user turned redaction off\]\n/)
  assert.equal(off.notifications[0]!.params.update.title, 'cheapshot -80% (150→30 tok, 2 imgs), redaction is OFF')
  assert.match(readFileSync(off.proxyLog, 'utf8'), /sent as text, redaction OFF;/)

  const raw = start({ FAKE_CHEAPSHOT_REDACTED: '"redacted":false' })
  t.after(raw.stop)
  assert.ok((await raw.request(2, 'session/prompt', { sessionId: 'sess_1', prompt: PROMPT })).error)
  assert.deepEqual(raw.agyLines().filter(m => m.method === 'session/prompt'), [])
})

test('when a read fails the whole prompt is rejected and nothing is forwarded', async t => {
  const p = start({ FAKE_CHEAPSHOT_EXIT: '1' })
  t.after(p.stop)

  const turn = await p.request(2, 'session/prompt', { sessionId: 'sess_1', prompt: PROMPT })
  assert.equal(turn.error.code, 1001)
  assert.equal(turn.error.message, 'cheapshot: image not read, message not sent')

  // Lines go to agy in order, so once this later request is answered the rejected prompt would
  // already be in agy's log if it had been forwarded.
  await p.request(3, 'session/new', { cwd: '/', mcpServers: [] })
  assert.deepEqual(p.agyLines().map(m => m.method), ['session/new'])
  assert.deepEqual(p.notifications, [])
})

test('an agy error on a converted prompt sends no savings row', async t => {
  // A session-level update before the error says nothing about the prompt, so it releases no row.
  const p = start({ FAKE_AGY_PROMPT_ERROR: '1', FAKE_AGY_COMMANDS_UPDATE: '1' })
  t.after(p.stop)

  const turn = await p.request(2, 'session/prompt', { sessionId: 'sess_1', prompt: PROMPT })
  assert.equal(turn.error.message, 'unknown session')
  assert.deepEqual(p.notifications.map(m => m.params.update.sessionUpdate), ['available_commands_update'])
})
