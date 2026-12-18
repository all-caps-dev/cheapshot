// TypeScript. Both tests run the desktop launcher with a fake app and a fake Codex binary.
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { copyFileSync, existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test, type TestContext } from 'node:test'

const launcher = join(import.meta.dirname, '../src/desktop.ts')
const bin = join(import.meta.dirname, 'fake-bin')

function fixture(t: TestContext) {
  const dir = mkdtempSync(join(tmpdir(), 'cheapshot desktop test-'))
  const pid = join(dir, 'app.pid')
  const reply = join(dir, 'reply.json')
  const engine = join(dir, 'engine.jsonl')
  t.after(() => {
    const appPid = existsSync(pid) ? Number(readFileSync(pid, 'utf8')) : 0
    if (appPid > 1) process.kill(appPid, 'SIGTERM')
    rmSync(dir, { recursive: true, force: true })
  })
  const launch = (script: string) => spawnSync(process.execPath, [script], {
    encoding: 'utf8', timeout: 10_000,
    env: {
      PATH: '/usr/bin:/bin', TMPDIR: dir,
      CHEAPSHOT_DESKTOP_BIN: join(bin, 'desktop'),
      CHEAPSHOT_CODEX_BIN: join(bin, 'codex'),
      FAKE_APP_PID: pid, FAKE_APP_REPLY: reply, FAKE_CODEX_LOG: engine,
    },
  })
  return { dir, pid, reply, engine, launch }
}

test('the app gets the proxy marker on its own model/list response', t => {
  const f = fixture(t)
  const result = f.launch(launcher)
  assert.equal(result.status, 0, result.stderr)
  assert.match(result.stdout, /Verified cheapshot-codex-proxy\/1 on model\/list/)
  assert.equal(JSON.parse(readFileSync(f.engine, 'utf8')).method, 'model/list')
  assert.equal(JSON.parse(readFileSync(f.reply, 'utf8')).result.cheapshotProxy, 'cheapshot-codex-proxy/1')
})

test('a missing proxy stops the launcher before it starts the app or engine', t => {
  const f = fixture(t)
  const isolated = join(f.dir, 'desktop.ts')
  copyFileSync(launcher, isolated)
  const result = f.launch(isolated)
  assert.equal(result.status, 1, result.stderr)
  assert.match(result.stderr, /proxy is missing or not executable/)
  assert.equal(existsSync(f.pid), false)
  assert.equal(existsSync(f.engine), false)
})
