#!/usr/bin/env node
// TypeScript, run directly by Node's built-in type stripping (Node 22.18 or newer, no build step).
// Only erasable syntax is used (no enums, no parameter properties), so Node can strip the types.
//
// cheapshot codex-proxy: a stdio pass-through in front of `codex app-server` (CHE-922).
//
// The Codex clients talk to `codex app-server` over stdio, one JSON-RPC message per line.
// This proxy sits in the middle and changes three things:
//   1. `model/list` answers: every model gets `image` in `inputModalities`, so the client lets a
//      person paste or drag an image, and the result carries PROXY_MARKER so a launcher can check
//      that the proxy is the engine it is talking to.
//   2. `turn/start`, `turn/steer`, `thread/queue/add` and `thread/queue/update` requests: every
//      image item in `params.input` (`localImage`, or `image` with an inline data: URL) is read on
//      this Mac by cheapshot and replaced with its redacted OCR text, through one shared
//      converter. If any image cannot be read, the whole request is answered with a JSON-RPC
//      error and nothing is forwarded. A remote URL or an uploaded file id is refused the same
//      way, since there are no local bytes to read, and so is a `turn/start` whose `toolOutput`
//      holds an `input_image` item. A request with an image whose typed text holds the `#pixels`
//      marker is refused before any read: Codex never gets pixels, so the marker cannot be met.
//   3. After conversion the client gets one counts-only hook completion.
// Every client line is checked at the one point it is written to the engine, whatever its method:
// a line holding an image (an image-typed item, an `imageUrl` or `image_url` key, or a string
// starting `data:image/`, at any depth) is blocked there, not sent. A request gets a JSON-RPC
// error, an answer to an engine request goes to the engine as an error, and a notification or a
// batch (a JSON array) is dropped. So the logged count of image items forwarded is 0 by
// construction. A `turn/interrupt` cancels a read in progress, and answers to engine requests
// skip the queue, so a slow read cannot hold up a cancel or an approval.
//
// Everything else passes through unchanged, in order. A run without the `app-server` subcommand
// (`codex --version`, say) runs the real binary directly.
//
// Environment:
//   CHEAPSHOT_CODEX_BIN        the real codex binary (required; the proxy never guesses it)
//   CHEAPSHOT_BIN              the cheapshot binary (default: Homebrew paths, then PATH)
//   CHEAPSHOT_CODEX_PROXY_LOG  also append the log lines to this file (they always go to stderr)
//   CHEAPSHOT_CODEX_READY_FILE set by the desktop launcher and stripped before the engine starts

import { spawn, execFile } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { appendFileSync, existsSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'

/** Added to every `model/list` result; a launcher checks for it. */
export const PROXY_MARKER = 'cheapshot-codex-proxy/1'

/** Methods whose `params.input` is converted. All go through convertInput. */
const TURN_METHODS = new Set(['turn/start', 'turn/steer', 'thread/queue/add', 'thread/queue/update'])

/** Item types the engine treats as an image, in user input and in tool output. */
const IMAGE_TYPES = new Set(['image', 'localImage', 'input_image', 'inputImage'])

/** Keys that carry an image by URL in Codex payloads (`inputImage` in tool output, Responses items). */
const IMAGE_KEYS = ['imageUrl', 'image_url']

/** The `#pixels` marker from cheapshot's Claude Code paste plugin: a whole word, any case. */
const PIXELS_MARKER = /(^|\s)#pixels(?=\s|$)/i

/** The refusal for `#pixels` on a request with an image: Codex gets images only as redacted text. */
export const PIXELS_REFUSED = '#pixels is not supported in Codex: images reach the model only as redacted text. Remove #pixels to send the image as text'

/** How long reading all of one request's images may take before the request is rejected. */
const DEADLINE_MS = 120_000

/** JSON-RPC error code for a request the proxy refused (server-defined range). */
const REFUSED_CODE = -32000

type Json = Record<string, unknown>
type Item = Json & { type?: unknown }

/** `unredacted`: a person ran `cheapshot redaction off`, so the text was sent as read. */
type Counts = { imageTokens: number; textTokens: number; redactions: number; unredacted?: boolean }
export type Read = Counts & { text: string; saved: number }

/** Match paste-plugin/hooks/core.ts shortLine while keeping this proxy standalone. */
function savingsLine(n: number, { imageTokens, textTokens, redactions, unredacted }: Counts): string {
  const many = n === 1 ? '' : `, ${n} imgs`
  const secrets = unredacted ? 'redaction is OFF' : redactions === 0 ? '0 secrets' : `${redactions} secret${redactions === 1 ? '' : 's'} redacted`
  if (imageTokens <= 0) return `cheapshot ${textTokens} tok of text${many}, ${secrets}`
  const diff = imageTokens - textTokens
  const pct = Math.floor((Math.abs(diff) * 100) / imageTokens)
  return `cheapshot ${diff >= 0 ? '-' : '+'}${pct}% (${imageTokens}→${textTokens} tok${many}), ${secrets}`
}

/** Reads one image file and returns its redacted text and tokens saved, or throws. `signal` cancels the read. */
export type Ocr = (file: string, signal?: AbortSignal) => Promise<Read>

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

/**
 * Runs `cheapshot --json --session codex-proxy -- <file>` and returns the redacted text, or throws
 * Refused. The session tag lets `cheapshot --ledger --by-session` show this proxy's reads apart.
 * The `--` ends cheapshot's option parsing, so a path like `--clipboard` or `--newest` is read as
 * a file, never a flag (the MCP server does the same, #290).
 */
export const cheapshotOcr: Ocr = (file, signal) =>
  new Promise((resolve, reject) => {
    execFile(cheapshotBin(), ['--json', '--session', 'codex-proxy', '--', file], { maxBuffer: 64 * 1024 * 1024, signal }, (err, stdout) => {
      if (signal?.aborted) {
        const timedOut = (signal.reason as Error | undefined)?.name === 'TimeoutError'
        return reject(new Refused(timedOut ? `reading the images took over ${DEADLINE_MS / 1000} s` : 'cancelled by turn/interrupt'))
      }
      if (err) return reject(new Refused(`cheapshot failed: ${err.message.split('\n')[0]}`))
      let out: {
        redacted?: unknown; redaction_switch?: unknown; image_tokens?: unknown; text_tokens?: unknown
        results?: Array<{ text?: unknown; error?: unknown; redactions?: Record<string, unknown> }>
      }
      try { out = JSON.parse(stdout) } catch { return reject(new Refused('cheapshot printed no JSON')) }
      // Only text cheapshot says it redacted goes on (cheapshot 0.7.1 and newer say so).
      // The one exception is a person's own `cheapshot redaction off`, which it names.
      const unredacted = out.redacted === false && out.redaction_switch === 'off'
      if (out.redacted !== true && !unredacted) return reject(new Refused('cheapshot did not say it redacted the text'))
      const r = out.results?.[0]
      if (!r || r.error || typeof r.text !== 'string') return reject(new Refused('cheapshot returned no text for the image'))
      // Tokens saved, with cheapshot's own formula (Pipeline.savings): image tokens minus text
      // tokens, never below 0. The --json output carries both counts but no `saved` field.
      const img = typeof out.image_tokens === 'number' ? out.image_tokens : 0
      const txt = typeof out.text_tokens === 'number' ? out.text_tokens : 0
      let redactions = 0
      for (const count of Object.values(r.redactions ?? {})) {
        if (typeof count === 'number') redactions += count
      }
      resolve({ text: r.text, saved: Math.max(0, img - txt), imageTokens: img, textTokens: txt, redactions, ...(unredacted ? { unredacted } : {}) })
    })
  })

/** File extension for an inline image's MIME type; cheapshot reads by content, this is a hint. */
function extFor(mime: string): string {
  const sub = mime.split('/')[1] ?? 'png'
  return /^[a-z0-9.+-]{1,16}$/.test(sub) ? sub.replace('+xml', '') : 'png'
}

/** Writes a data: URL's bytes to a private temp folder, reads it, removes the folder. */
async function ocrDataUrl(url: string, ocr: Ocr, signal?: AbortSignal): Promise<Read> {
  const m = /^data:(image\/[^;,]+);base64,(.*)$/s.exec(url)
  if (!m) throw new Refused('an inline image is not a base64 data: URL')
  const dir = mkdtempSync(join(tmpdir(), 'cheapshot-codex-proxy-')) // mode 700
  try {
    const file = join(dir, `image.${extFor(m[1]!)}`)
    writeFileSync(file, Buffer.from(m[2]!, 'base64'), { mode: 0o600 })
    return await ocr(file, signal)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
}

/** True for an item the engine would treat as an image. */
function isImage(item: Item): boolean {
  return typeof item.type === 'string' && IMAGE_TYPES.has(item.type)
}

/**
 * Counts images anywhere in a parsed message: the check on what actually leaves. An object that is
 * image-typed or has an image URL key counts once; any other string starting `data:image/` counts
 * too, whatever field holds it.
 */
export function countImages(value: unknown): number {
  if (typeof value === 'string') return value.startsWith('data:image/') ? 1 : 0
  if (Array.isArray(value)) return value.reduce((n: number, v) => n + countImages(v), 0)
  if (value === null || typeof value !== 'object') return 0
  if (isImage(value as Item) || IMAGE_KEYS.some(k => k in value)) return 1
  let n = 0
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
 * item replaced by a text item holding cheapshot's redacted OCR text, the number of images
 * converted, and the tokens those reads saved in total. Throws Refused when any image cannot be
 * read, so the caller forwards nothing.
 */
export async function convertInput(input: readonly Item[], ocr: Ocr, signal?: AbortSignal): Promise<{
  input: Item[]; converted: number; saved: number; counts: Counts
}> {
  const out: Item[] = []
  let n = 0
  let saved = 0
  const counts: Counts = { imageTokens: 0, textTokens: 0, redactions: 0 }
  for (const item of input) {
    if (!isImage(item)) { out.push(item); continue }
    n += 1
    let read: Read
    if (item.type === 'localImage') {
      if (typeof item.path !== 'string' || item.path === '') throw new Refused(`image ${n} has no path`)
      read = await ocr(item.path, signal)
    } else if (typeof item.url === 'string' && item.url.startsWith('data:')) {
      read = await ocrDataUrl(item.url, ocr, signal)
    } else {
      // A remote URL or an uploaded file id: no local bytes to read, so it cannot be sent.
      throw new Refused(`image ${n} is not a local file or inline data, so it cannot be read on this Mac`)
    }
    saved += read.saved
    counts.imageTokens += read.imageTokens
    counts.textTokens += read.textTokens
    counts.redactions += read.redactions
    if (read.unredacted) counts.unredacted = true
    const body = read.text.trim() === '' ? '(no text found)' : read.text
    out.push({
      type: 'text',
      text: `[image ${n}, read on device by cheapshot: OCR text, ${read.unredacted ? 'NOT redacted: the user turned redaction off' : 'secrets redacted'}]\n${body}\n[end of image ${n}]`,
      text_elements: [],
    })
  }
  return { input: out, converted: n, saved, counts }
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

  // Only the desktop launcher requests a receipt. Keep it out of the engine's environment.
  let ready = process.env.CHEAPSHOT_CODEX_READY_FILE
  delete process.env.CHEAPSHOT_CODEX_READY_FILE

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
  // Savings rows waiting on the engine's answer, by request id: sent only when it accepts the request.
  const pendingRows = new Map<string, Json>()
  let forwardedImages = 0

  /**
   * The one place client lines reach the engine. A line holding an image is blocked here, whatever
   * its method: a request is answered with an error, an answer to an engine request goes to the
   * engine as an error (so the engine does not wait on it), anything else is dropped. A JSON array
   * (a batch) is never forwarded. `msg` is the parsed line, or undefined when it is not JSON.
   */
  const toEngine = (line: string, msg: unknown) => {
    const n = Array.isArray(msg) ? 0 : countImages(msg)
    if (n === 0 && !Array.isArray(msg)) {
      engine.stdin.write(line + '\n')
      return
    }
    const why = Array.isArray(msg) ? 'batches are not supported' : `it holds ${n} image item(s) the proxy does not convert`
    const m = (Array.isArray(msg) ? {} : msg) as Json
    const method = typeof m.method === 'string' ? m.method : m.id !== undefined ? 'response' : 'message'
    log(`${method}: blocked, nothing forwarded (${why}); image items forwarded: ${forwardedImages}`)
    const error = { code: REFUSED_CODE, message: `cheapshot: message not sent: ${why}` }
    // Each request in a refused batch gets its own error, so the client does not wait on it.
    if (Array.isArray(msg)) for (const r of msg as Json[]) if (r && r.id !== undefined && r.method !== undefined) toClient({ id: r.id, error })
    if (m.id !== undefined && m.method !== undefined) toClient({ id: m.id, error })
    else if (m.id !== undefined) engine.stdin.write(JSON.stringify({ id: m.id, error }) + '\n')
  }

  // Client to engine, in order: a turn waits for its OCR, and every later request waits behind it,
  // so nothing overtakes a rejected or converting turn. Two exceptions: an answer to an engine
  // request (no method) goes at once, and a turn/interrupt also cancels the read in progress.
  let queue = Promise.resolve()
  let reading: AbortController | null = null
  eachLine(
    process.stdin,
    line => {
      let msg: unknown
      try { msg = JSON.parse(line) } catch { msg = undefined }
      const m = (msg && typeof msg === 'object' && !Array.isArray(msg) ? msg : {}) as Json
      if (m.method === undefined && m.id !== undefined) { toEngine(line, msg); return }
      if (m.method === 'turn/interrupt') reading?.abort()
      queue = queue.then(() => handleClientLine(line, msg)).catch(e => log(`internal error: ${(e as Error).message}`))
    },
    () => { queue = queue.then(() => { engine.stdin.end() }) },
  )

  async function handleClientLine(line: string, parsed: unknown): Promise<void> {
    if (typeof parsed !== 'object' || parsed === null || Array.isArray(parsed)) { toEngine(line, parsed); return }
    const msg = parsed as Json
    const method = msg.method
    if (method === 'model/list' && msg.id !== undefined) modelListIds.add(String(msg.id))
    if (typeof method !== 'string' || !TURN_METHODS.has(method)) { toEngine(line, msg); return }
    reading = new AbortController()

    const params = (msg.params ?? {}) as Json
    const input = Array.isArray(params.input) ? (params.input as Item[]) : []
    try {
      // Tool output sent with turn/start can carry images too; it is refused, not converted.
      // `#pixels` asks for the image itself, which Codex never gets: refuse before any read.
      if (input.some(isImage) && input.some(i => i.type === 'text' && typeof i.text === 'string' && PIXELS_MARKER.test(i.text))) {
        throw new Refused(PIXELS_REFUSED)
      }
      const toolOutput = (params.toolOutput ?? null) as Json | null
      if (toolOutput && countImages(toolOutput.output) > 0) throw new Refused('the tool output holds an image')
      // One deadline for the whole request, however many images it holds, so a hung read cannot
      // hold the session even when the client has no turn id to interrupt with yet.
      const signal = AbortSignal.any([reading.signal, AbortSignal.timeout(DEADLINE_MS)])
      const start = Date.now()
      const { input: next, converted, saved, counts } = await convertInput(input, ocr, signal)
      const out = { ...msg, params: { ...params, input: next } }
      // The check on what actually leaves: any image item left means refuse, never forward.
      const leaving = countImages(out)
      if (leaving > 0) throw new Refused(`${leaving} image item(s) left after conversion`)
      // Starts and queue changes have no turn id yet. The TUI renders a completed thread hook's first
      // warning inline beside "Hook". The row waits for the engine's answer: an error drops it.
      if (converted > 0 && typeof params.threadId === 'string' && msg.id !== undefined) {
        const end = Date.now()
        pendingRows.set(String(msg.id), {
          method: 'hook/completed',
          params: {
            threadId: params.threadId, turnId: null,
            run: {
              id: `cheapshot-${randomUUID()}`, eventName: 'userPromptSubmit', handlerType: 'command',
              executionMode: 'sync', scope: 'thread', sourcePath: 'cheapshot-codex-proxy', source: 'unknown',
              displayOrder: 0, status: 'completed', statusMessage: null,
              startedAt: Math.floor(start / 1000), completedAt: Math.floor(end / 1000), durationMs: end - start,
              entries: [{ kind: 'warning', text: savingsLine(converted, counts) }],
            },
          },
        })
      }
      toEngine(JSON.stringify(out), out)
      forwardedImages += countImages(out) // 0: checked just above and again in toEngine
      if (converted > 0) log(`${method}: ${converted} image item(s) sent as ${counts.unredacted ? 'text, redaction OFF' : 'redacted text'}; image items forwarded: ${forwardedImages}; tokens saved: ${saved}`)
    } catch (e) {
      const why = e instanceof Refused ? e.message : `unexpected error: ${(e as Error).message}`
      log(`${method}: rejected, nothing forwarded (${why}); image items forwarded: ${forwardedImages}`)
      if (msg.id !== undefined) {
        toClient({ id: msg.id, error: { code: REFUSED_CODE, message: `cheapshot: image not read, message not sent: ${why}` } })
      }
    } finally {
      reading = null
    }
  }

  // Engine to client: pass through, rewriting only the answers to our tracked model/list calls.
  eachLine(engine.stdout, line => {
    let msg: Json
    try { msg = JSON.parse(line) } catch { toClient(line); return }
    // An accepted request gets its savings row just before its answer, so ahead of the turn's items.
    const row = msg && typeof msg === 'object' && msg.id !== undefined && msg.method === undefined ? pendingRows.get(String(msg.id)) : undefined
    if (row) {
      pendingRows.delete(String(msg.id))
      if (msg.error === undefined) toClient(row)
    }
    if (msg && typeof msg === 'object' && msg.id !== undefined && msg.method === undefined && modelListIds.delete(String(msg.id))) {
      if (msg.result && typeof msg.result === 'object') {
        const result = rewriteModelList(msg.result as Json)
        process.stdout.write(JSON.stringify({ ...msg, result }) + '\n', err => {
          if (err || !ready) return
          try { writeFileSync(ready, `${result.cheapshotProxy} ${process.pid}\n`, { mode: 0o600, flag: 'wx' }) }
          catch { log('could not confirm model/list to the desktop launcher') }
          ready = undefined
        })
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
