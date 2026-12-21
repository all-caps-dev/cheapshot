// TypeScript, Node 22.18+. T3 supplies its own environment and expects a binary named agy.
import { accessSync, constants, existsSync, mkdirSync, readFileSync, realpathSync, renameSync, rmSync, statSync, writeFileSync } from 'node:fs'
import { delimiter, join, resolve } from 'node:path'
import { parseArgs } from 'node:util'

function executable(file: string): boolean {
  try {
    accessSync(file, constants.X_OK)
    return statSync(file).isFile()
  } catch {
    return false
  }
}

function findCheapshot(): string {
  for (const dir of process.env.PATH?.split(delimiter) ?? []) {
    const file = resolve(dir, 'cheapshot')
    if (executable(file)) return file
  }
  throw new Error('cheapshot not found on PATH. Supply --cheapshot <bin>.')
}

// process.execPath is the resolved binary. Under Homebrew that sits in a versioned folder which the
// next Node upgrade deletes, so prefer a PATH entry (/opt/homebrew/bin/node) that leads to it.
function findNode(): string {
  const real = realpathSync(process.execPath)
  for (const dir of process.env.PATH?.split(delimiter) ?? []) {
    const file = resolve(dir, 'node')
    if (file !== real && executable(file) && realpathSync(file) === real) return file
  }
  return process.execPath
}

// A single quote in a POSIX shell literal needs to be quoted separately.
function quote(value: string): string {
  return `'${value.replaceAll("'", `'"'"'`)}'`
}

function makeLauncher(): void {
  const { positionals, values } = parseArgs({
    allowPositionals: true,
    options: { agy: { type: 'string' }, cheapshot: { type: 'string' }, log: { type: 'string' } },
  })
  if (positionals.length !== 1 || !values.agy) {
    throw new Error('Usage: node make-launcher.ts <out-dir> --agy <real agy> [--cheapshot <bin>] [--log <file>]')
  }

  const dir = resolve(positionals[0])
  const launcher = join(dir, 'agy')
  const agy = resolve(values.agy)
  if (!executable(agy)) throw new Error(`--agy is missing or not executable: ${agy}`)
  if (existsSync(launcher) && realpathSync(launcher) === realpathSync(agy)) {
    throw new Error('--agy must point to the real binary, not the output launcher')
  }
  // Another generated launcher is not the real agy either: chaining launchers reads every image
  // twice, and two that point at each other start Node processes without end.
  if (readFileSync(agy).subarray(0, 4096).toString('latin1').includes('CHEAPSHOT_AGY_BIN=')) {
    throw new Error('--agy must point to the real binary, not a generated launcher')
  }
  const cheapshot = values.cheapshot === undefined ? findCheapshot() : resolve(values.cheapshot)
  if (!executable(cheapshot)) throw new Error(`--cheapshot is missing or not executable: ${cheapshot}`)
  const proxy = join(import.meta.dirname, 'proxy.ts')
  const log = values.log ? resolve(values.log) : ''
  const script = `#!/bin/sh
export CHEAPSHOT_AGY_BIN=${quote(agy)}
export CHEAPSHOT_BIN=${quote(cheapshot)}
export CHEAPSHOT_AGY_PROXY_LOG=${quote(log)}
node=${quote(findNode())}
# Some version managers put a temporary link on PATH. Without it, use the binary it led to.
[ -x "$node" ] || node=${quote(process.execPath)}
exec "$node" ${quote(proxy)} "$@"
`

  // Replace the launcher in one step so clients never start a partially written script.
  mkdirSync(dir, { recursive: true })
  const temp = join(dir, `.agy-${process.pid}`)
  writeFileSync(temp, script, { flag: 'wx', mode: 0o755 })
  try {
    renameSync(temp, launcher)
  } catch (err) {
    rmSync(temp, { force: true })
    throw err
  }
  console.log(launcher)
}

try {
  makeLauncher()
} catch (err) {
  console.error((err as Error).message)
  process.exitCode = 1
}
