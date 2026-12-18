#!/usr/bin/env node
// TypeScript, Node 22.18+. Launch the app executable directly so it inherits this environment.
import { execFileSync, spawn } from 'node:child_process'
import { accessSync, constants, mkdtempSync, readFileSync, realpathSync, statSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { delimiter, dirname, isAbsolute, join } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'

function executable(name: string, file?: string): string {
  if (!file || !isAbsolute(file)) throw new Error(`Set ${name} to an absolute executable path`)
  try {
    accessSync(file, constants.X_OK)
    if (statSync(file).isFile()) return file
  } catch { /* give the same diagnostic for missing and inaccessible files */ }
  throw new Error(`${name} is missing or not executable: ${file}`)
}

async function launch(): Promise<void> {
  const proxy = executable('proxy', join(import.meta.dirname, 'proxy.ts'))
  const real = executable('CHEAPSHOT_CODEX_BIN', process.env.CHEAPSHOT_CODEX_BIN)
  if (realpathSync(real) === realpathSync(proxy)) throw new Error('CHEAPSHOT_CODEX_BIN names the proxy itself')
  const app = executable('CHEAPSHOT_DESKTOP_BIN', process.env.CHEAPSHOT_DESKTOP_BIN ?? '/Applications/ChatGPT.app/Contents/MacOS/ChatGPT')
  if ([app, real].some(file => realpathSync(file) === import.meta.filename)) throw new Error('An executable path points back to the launcher')

  // On macOS `comm` is the full executable path, so this finds a running instance of the same app.
  const appPath = realpathSync(app)
  const running = execFileSync('ps', ['-axo', 'pid=,comm='], { encoding: 'utf8' }).split('\n')
    .some(row => { const comm = row.trim().replace(/^\d+\s+/, ''); return comm.length > 0 && comm === appPath })
  if (running) throw new Error('ChatGPT is already running. Fully quit it with Command-Q first.')

  // A fresh private directory prevents a previous launch from satisfying this check.
  const dir = mkdtempSync(join(tmpdir(), 'cheapshot-desktop-'))
  const log = join(dir, 'proxy.log')
  const ready = join(dir, 'ready')
  writeFileSync(log, '', { mode: 0o600 })
  const child = spawn(app, [], {
    detached: true,
    stdio: 'ignore',
    env: {
      ...process.env,
      PATH: [dirname(process.execPath), process.env.PATH].filter(Boolean).join(delimiter),
      CODEX_CLI_PATH: proxy,
      CHEAPSHOT_CODEX_BIN: real,
      CHEAPSHOT_CODEX_PROXY_LOG: log,
      CHEAPSHOT_CODEX_READY_FILE: ready,
    },
  })
  let failure: Error | undefined
  child.once('error', err => { failure = err })
  child.once('exit', () => { failure = new Error('App exited before verification. Quit any existing instance first.') })
  child.unref()

  console.log(`Proxy log: ${log}`)
  console.log('Open a local Codex thread. Wait for verification before pasting or dragging images.')
  const deadline = Date.now() + 60_000
  while (Date.now() < deadline) {
    await delay(100)
    if (failure) throw failure
    let line: string
    try { line = readFileSync(ready, 'utf8') } catch (err) {
      if ((err as NodeJS.ErrnoException).code === 'ENOENT') continue
      throw err
    }
    const match = /^cheapshot-codex-proxy\/1 (\d+)\n$/.exec(line)
    if (!match) continue
    try {
      process.kill(Number(match[1]), 0) // Check that the proxy which answered is still running.
    } catch (err) {
      if ((err as NodeJS.ErrnoException).code === 'ESRCH') {
        throw new Error('the proxy that answered has exited; quit the app and relaunch')
      }
      throw err
    }
    console.log('Verified cheapshot-codex-proxy/1 on model/list.')
    return
  }
  throw new Error('No verified proxy response within 60 seconds. Quit the app and check the local engine override.')
}

launch().catch(err => {
  console.error(`Desktop launch failed: ${err.message} Do not paste or drag images.`)
  process.exitCode = 1
})
