// TypeScript. Run the generated shell file with the same fake engines as the proxy tests.
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { accessSync, constants, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { test } from 'node:test'

const generator = join(import.meta.dirname, '..', 'src', 'make-launcher.ts')
const fakes = join(import.meta.dirname, 'fake-bin')

test('generated agy runs the proxy and forwards one image as redacted text only', t => {
  const dir = mkdtempSync(join(tmpdir(), 'agy-launcher-'))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const out = join(dir, 'bin')
  const log = join(dir, 'proxy.log')
  const agyLog = join(dir, 'agy.jsonl')
  const made = spawnSync(process.execPath, [
    generator, out, '--agy', join(fakes, 'agy'), '--cheapshot', join(fakes, 'cheapshot'), '--log', log,
  ], { encoding: 'utf8' })
  assert.equal(made.status, 0, made.stderr)
  assert.deepEqual(readdirSync(out), ['agy'])
  const launcher = join(out, 'agy')
  accessSync(launcher, constants.X_OK)

  const image = { type: 'image', mimeType: 'image/png', data: Buffer.from('synthetic').toString('base64') }
  const requests = [
    { jsonrpc: '2.0', id: 1, method: 'initialize', params: { protocolVersion: 2, clientCapabilities: {} } },
    { jsonrpc: '2.0', id: 2, method: 'session/prompt', params: { sessionId: 's', prompt: [image] } },
  ]
  const run = spawnSync(launcher, ['acp'], {
    cwd: dir,
    env: {
      PATH: dirname(process.execPath), // Only the fake agy's /usr/bin/env node needs this.
      FAKE_AGY_LOG: agyLog,
      FAKE_CHEAPSHOT_ARGV: join(dir, 'cheapshot-argv.txt'),
    },
    input: requests.map(request => JSON.stringify(request) + '\n').join(''),
    encoding: 'utf8',
  })
  assert.equal(run.status, 0, run.stderr)
  const [init] = run.stdout.trim().split('\n').map(line => JSON.parse(line))
  assert.equal(init.result._meta.cheapshotProxy, 'cheapshot-agy-proxy/1')
  const sent = readFileSync(agyLog, 'utf8').trim().split('\n').map(line => JSON.parse(line))
  const prompt = sent.find(msg => msg.method === 'session/prompt').params.prompt
  assert.deepEqual(prompt.map((block: { type: string }) => block.type), ['text'])
  assert.match(prompt[0].text, /\[AWS_KEY\]/)
  assert.match(readFileSync(log, 'utf8'), /session\/prompt: .*image items forwarded: 0/)
})

test('a non-executable --agy fails without writing a launcher', t => {
  const dir = mkdtempSync(join(tmpdir(), 'agy-launcher-'))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const file = join(dir, 'plain-file')
  writeFileSync(file, '', { mode: 0o600 })
  const made = spawnSync(process.execPath, [
    generator, dir, '--agy', file, '--cheapshot', join(fakes, 'cheapshot'),
  ], { encoding: 'utf8' })
  assert.equal(made.status, 1, made.stderr)
  assert.match(made.stderr, /--agy/)
  assert.deepEqual(readdirSync(dir), ['plain-file'])
})
