#!/usr/bin/env node
// TypeScript, run directly by Node's built-in type stripping (Node 22.18 or newer, no build step).
// Only erasable syntax is used (no enums, no parameter properties), so Node can strip the types.
//
// cheapshot codex-proxy: a stdio pass-through in front of `codex app-server` (CHE-922).
//
// The Codex clients talk to `codex app-server` over stdio, one JSON-RPC message per line.
// This proxy sits in the middle and changes two things:
//   1. `model/list` answers: every model gets `image` in `inputModalities`, so the client lets a
//      person paste or drag an image, and the result carries PROXY_MARKER so a launcher can check
//      that the proxy is the engine it is talking to.
//   2. `turn/start`, `turn/steer`, `thread/queue/add` and `thread/queue/update` requests: every
//      image item in `params.input` (`localImage`, or `image` with an inline data: URL) is read on
//      this Mac by cheapshot and replaced with its redacted OCR text, through one shared
//      converter. If any image cannot be read, the whole request is answered with a JSON-RPC
//      error and nothing is forwarded. A remote URL or an uploaded file id is refused the same
//      way, since there are no local bytes to read, and so is a `turn/start` whose `toolOutput`
//      holds an `input_image` item.
// Every client line is checked at the point it is written to the engine: image items in it
// (`localImage`, `image`, `input_image`, at any depth, any method) are counted, and the count of
// image items forwarded is logged. It must stay 0; a line from one of the methods above that
// still holds one is refused, not sent.
//
// Everything else passes through unchanged, in order. A run without the `app-server` subcommand
// (`codex --version`, say) runs the real binary directly.
//
// Environment:
//   CHEAPSHOT_CODEX_BIN        the real codex binary (required; the proxy never guesses it)
//   CHEAPSHOT_BIN              the cheapshot binary (default: Homebrew paths, then PATH)
//   CHEAPSHOT_CODEX_PROXY_LOG  also append the log lines to this file (they always go to stderr)

import { spawn, execFile } from 'node:child_process'
import { appendFileSync, existsSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'

/** Added to every `model/list` result; a launcher checks for it. */
export const PROXY_MARKER = 'cheapshot-codex-proxy/1'

/** Methods whose `params.input` is converted. All go through convertInput. */
const TURN_METHODS = new Set(['turn/start', 'turn/steer', 'thread/queue/add', 'thread/queue/update'])

/** Item types the engine treats as an image, in user input and in tool output. */
const IMAGE_TYPES = new Set(['image', 'localImage', 'input_image'])

/** How long one cheapshot read may take before the turn is rejected. */
const OCR_TIMEOUT_MS = 120_000

/** JSON-RPC error code for a request the proxy refused (server-defined range). */
const REFUSED_CODE = -32000

type Json = Record<string, unknown>
type Item = Json & { type?: unknown }

/** Reads one image file and returns its redacted text, or throws. */
export type Ocr = (file: string) => Promise<string>

/** Thrown when a request must not be forwarded; the message goes back to the client. */
export class Refused extends Error {}

function log(line: string): void {
  const text = `cheapshot codex-proxy: ${line}\n`
  process.stderr.write(text)
  const file = process.env.CHEAPSHOT_CODEX_PROXY_LOG
  if (file) {
    try { appendFileSync(file, text) } catch { /* the stderr copy still stands */ }
  }
}

/** The cheapshot binary: CHEAPSHOT_BIN, then the Homebrew paths, then PATH. */
function cheapshotBin(): string {
  if (process.env.CHEAPSHOT_BIN) return process.env.CHEAPSHOT_BIN
  for (const p of ['/opt/homebrew/bin/cheapshot', '/usr/local/bin/cheapshot']) if (existsSync(p)) return p
  return 'cheapshot'
}

/** Runs `cheapshot --json <file>` and returns the redacted text, or throws Refused. */
export const cheapshotOcr: Ocr = file =>
  new Promise((resolve, reject) => {
    execFile(cheapshotBin(), ['--json', file], { timeout: OCR_TIMEOUT_MS, maxBuffer: 64 * 1024 * 1024 }, (err, stdout) => {
      if (err) return reject(new Refused(`cheapshot failed: ${err.message.split('\n')[0]}`))
      let out: { redacted?: unknown; results?: Array<{ text?: unknown; error?: unknown }> }
      try { out = JSON.parse(stdout) } catch { return reject(new Refused('cheapshot printed no JSON')) }
      // Only text cheapshot says it redacted goes on (cheapshot 0.7.1 and newer say so).
      if (out.redacted !== true) return reject(new Refused('cheapshot did not say it redacted the text'))
      const r = out.results?.[0]
      if (!r || r.error || typeof r.text !== 'string') return reject(new Refused('cheapshot returned no text for the image'))
      resolve(r.text)
    })
  })

/** File extension for an inline image's MIME type; cheapshot reads by content, this is a hint. */
function extFor(mime: string): string {
  const sub = mime.split('/')[1] ?? 'png'
  return /^[a-z0-9.+-]{1,16}$/.test(sub) ? sub.replace('+xml', '') : 'png'
}

/** Writes a data: URL's bytes to a private temp folder, reads it, removes the folder. */
async function ocrDataUrl(url: string, ocr: Ocr): Promise<string> {
  const m = /^data:(image\/[^;,]+);base64,(.*)$/s.exec(url)
  if (!m) throw new Refused('an inline image is not a base64 data: URL')
  const dir = mkdtempSync(join(tmpdir(), 'cheapshot-codex-proxy-')) // mode 700
  try {
    const file = join(dir, `image.${extFor(m[1]!)}`)
    writeFileSync(file, Buffer.from(m[2]!, 'base64'), { mode: 0o600 })
    return await ocr(file)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
}

/** True for an item the engine would treat as an image. */
function isImage(item: Item): boolean {
  return typeof item.type === 'string' && IMAGE_TYPES.has(item.type)
}

/** Counts image items anywhere in a parsed message: the check on what actually leaves. */
export function countImages(value: unknown): number {
  if (Array.isArray(value)) return value.reduce((n: number, v) => n + countImages(v), 0)
  if (value === null || typeof value !== 'object') return 0
  let n = isImage(value as Item) ? 1 : 0
  for (const v of Object.values(value)) n += countImages(v)
  return n
}

/**
 * Calls onLine for each line of a stream, split on "\n" only. Node's readline also splits at
 * U+2028 and U+2029, which JSON allows raw inside strings, so it would cut a message in two.
 */
function eachLine(stream: NodeJS.ReadableStream, onLine: (line: string) => void, onEnd: () => void): void {
  let buf = ''
  stream.setEncoding('utf8') // keeps a multi-byte character split across chunks whole
  stream.on('data', (chunk: string) => {
    buf += chunk
    let i: number
    while ((i = buf.indexOf('\n')) >= 0) {
      const line = buf.slice(0, i).replace(/\r$/, '')
      buf = buf.slice(i + 1)
      if (line !== '') onLine(line)
    }
  })
  stream.on('end', () => {
    if (buf.replace(/\r$/, '') !== '') onLine(buf.replace(/\r$/, ''))
    onEnd()
  })
}

/**
 * The shared converter for turn/start and turn/steer: returns a copy of `input` with every image
 * item replaced by a text item holding cheapshot's redacted OCR text. Throws Refused when any
 * image cannot be read, so the caller forwards nothing.
 */
export async function convertInput(input: readonly Item[], ocr: Ocr): Promise<{ input: Item[]; converted: number }> {
  const out: Item[] = []
  let n = 0
  for (const item of input) {
    if (!isImage(item)) { out.push(item); continue }
    n += 1
    let text: string
    if (item.type === 'localImage') {
      if (typeof item.path !== 'string' || item.path === '') throw new Refused(`image ${n} has no path`)
      text = await ocr(item.path)
    } else if (typeof item.url === 'string' && item.url.startsWith('data:')) {
      text = await ocrDataUrl(item.url, ocr)
    } else {
      // A remote URL or an uploaded file id: no local bytes to read, so it cannot be sent.
      throw new Refused(`image ${n} is not a local file or inline data, so it cannot be read on this Mac`)
    }
    const body = text.trim() === '' ? '(no text found)' : text
    out.push({
      type: 'text',
      text: `[image ${n}, read on device by cheapshot: OCR text, secrets redacted]\n${body}\n[end of image ${n}]`,
      text_elements: [],
    })
  }
  return { input: out, converted: n }
}

/** Adds `image` to every model's inputModalities and the marker to the result. */
export function rewriteModelList(result: Json): Json {
  const data = Array.isArray(result.data) ? result.data : []
  for (const model of data as Json[]) {
    const mods = Array.isArray(model.inputModalities) ? (model.inputModalities as unknown[]) : ['text']
    model.inputModalities = mods.includes('image') ? mods : [...mods, 'image']
  }
  return { ...result, cheapshotProxy: PROXY_MARKER }
}

/**
 * Runs the proxy between `client` (lines in, lines out) and an engine process. Exported so the
 * flow is the same in tests and in use; main() wires it to stdio.
 */
export function runProxy(argv: readonly string[], ocr: Ocr = cheapshotOcr): void {
  const real = process.env.CHEAPSHOT_CODEX_BIN
  if (!real) {
    process.stderr.write('cheapshot codex-proxy: set CHEAPSHOT_CODEX_BIN to the real codex binary\n')
    process.exit(2)
  }
  // Refuse to start ourselves: that would loop forever.
  try {
    if (realpathSync(real) === realpathSync(fileURLToPath(import.meta.url))) {
      process.stderr.write('cheapshot codex-proxy: CHEAPSHOT_CODEX_BIN names the proxy itself\n')
      process.exit(2)
    }
  } catch { /* a missing binary fails at spawn below */ }

  // Exit with the child's code once its streams are closed and our stdout has drained.
  const exitWith = (code: number | null, sig: NodeJS.Signals | null) => {
    process.stdout.write('', () => process.exit(code ?? (sig ? 1 : 0)))
  }

  // No app-server subcommand: nothing to rewrite, run the real binary with our stdio. The desktop
  // app puts options first (`codex -c key=value app-server --flag`), so look for it anywhere.
  if (!argv.includes('app-server')) {
    const child = spawn(real, argv, { stdio: 'inherit' })
    child.on('error', e => { process.stderr.write(`cheapshot codex-proxy: ${e.message}\n`); process.exit(127) })
    child.on('close', exitWith)
    return
  }

  const engine = spawn(real, argv, { stdio: ['pipe', 'pipe', 'inherit'] })
  engine.on('error', e => { process.stderr.write(`cheapshot codex-proxy: ${e.message}\n`); process.exit(127) })
  engine.on('close', exitWith)
  for (const s of ['SIGINT', 'SIGTERM', 'SIGHUP'] as const) process.on(s, () => engine.kill(s))

  const toClient = (msg: Json | string) => process.stdout.write((typeof msg === 'string' ? msg : JSON.stringify(msg)) + '\n')

  // Request ids of client `model/list` calls, so their answers can be rewritten.
  const modelListIds = new Set<string>()
  let forwardedImages = 0

  /** The one place client lines reach the engine: count the image items in what leaves. */
  const toEngine = (line: string, parsed?: unknown) => {
    let n = 0
    try { n = countImages(parsed === undefined ? JSON.parse(line) : parsed) } catch { /* not JSON: no items */ }
    if (n > 0) {
      forwardedImages += n
      log(`forwarded ${n} image item(s) in a client message; image items forwarded: ${forwardedImages}`)
    }
    engine.stdin.write(line + '\n')
  }

  // Client to engine, one line at a time and in order: a turn waits for its OCR, and every later
  // line waits behind it, so nothing overtakes a rejected or converting turn.
  let queue = Promise.resolve()
  eachLine(
    process.stdin,
    line => { queue = queue.then(() => handleClientLine(line)).catch(e => log(`internal error: ${(e as Error).message}`)) },
    () => { queue = queue.then(() => { engine.stdin.end() }) },
  )

  async function handleClientLine(line: string): Promise<void> {
    let msg: Json
    try { msg = JSON.parse(line) } catch { toEngine(line); return }
    if (typeof msg !== 'object' || msg === null || Array.isArray(msg)) { toEngine(line, msg); return }
    const method = msg.method
    if (method === 'model/list' && msg.id !== undefined) modelListIds.add(String(msg.id))
    if (typeof method !== 'string' || !TURN_METHODS.has(method)) { toEngine(line, msg); return }

    const params = (msg.params ?? {}) as Json
    const input = Array.isArray(params.input) ? (params.input as Item[]) : []
    try {
      // Tool output sent with turn/start can carry images too; it is refused, not converted.
      const toolOutput = (params.toolOutput ?? null) as Json | null
      if (toolOutput && countImages(toolOutput.output) > 0) throw new Refused('the tool output holds an image')
      const { input: next, converted } = await convertInput(input, ocr)
      const out = { ...msg, params: { ...params, input: next } }
      // The check on what actually leaves: any image item left means refuse, never forward.
      const leaving = countImages(out)
      if (leaving > 0) throw new Refused(`${leaving} image item(s) left after conversion`)
      toEngine(JSON.stringify(out), out)
      if (converted > 0) log(`${method}: ${converted} image item(s) sent as redacted text; image items forwarded: ${forwardedImages}`)
    } catch (e) {
      const why = e instanceof Refused ? e.message : `unexpected error: ${(e as Error).message}`
      log(`${method}: rejected, nothing forwarded (${why}); image items forwarded: ${forwardedImages}`)
      if (msg.id !== undefined) {
        toClient({ id: msg.id, error: { code: REFUSED_CODE, message: `cheapshot: image not read, message not sent: ${why}` } })
      }
    }
  }

  // Engine to client: pass through, rewriting only the answers to our tracked model/list calls.
  eachLine(engine.stdout, line => {
    let msg: Json
    try { msg = JSON.parse(line) } catch { toClient(line); return }
    if (msg && typeof msg === 'object' && msg.id !== undefined && msg.method === undefined && modelListIds.delete(String(msg.id))) {
      if (msg.result && typeof msg.result === 'object') {
        toClient({ ...msg, result: rewriteModelList(msg.result as Json) })
        return
      }
    }
    toClient(line)
  }, () => {})
}

// Run when executed directly, not when imported by the tests.
if (process.argv[1] && realpathSync(process.argv[1]) === realpathSync(fileURLToPath(import.meta.url))) {
  runProxy(process.argv.slice(2))
}
